import Foundation
import Synchronization

enum WidgetSnapshotError: Error, Equatable, Sendable {
    case appGroupUnavailable(String)
    case tooManyHosts(max: Int, actual: Int)
    case tooManyGroups(max: Int, actual: Int)
    case payloadTooLarge(maxBytes: Int, actualBytes: Int)
    case unsupportedSchemaVersion(Int)
    case corruptPayload(String)
    case writeFailed(String)
}

enum WidgetAppGroup {
    static let defaultSuiteIdentifier = "group.uk.co.comonad.vetro"
    static let infoPlistKey = "VetroAppGroupIdentifier"

    static func suiteIdentifier(bundle: Bundle = .main) -> String {
        let configured = bundle.object(forInfoDictionaryKey: infoPlistKey) as? String
        return resolvedSuiteIdentifier(configured: configured)
    }

    static func resolvedSuiteIdentifier(configured: String?) -> String {
        guard let raw = configured?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("group."),
              !raw.contains("$("),
              raw.count > "group.".count
        else {
            return defaultSuiteIdentifier
        }
        return raw
    }
}

protocol WidgetSnapshotBackend: Sendable {
    func readData(forKey key: String) throws(WidgetSnapshotError) -> Data?
    func writeData(_ data: Data, forKey key: String) throws(WidgetSnapshotError)
    func removeData(forKey key: String) throws(WidgetSnapshotError)
}

struct AppGroupWidgetSnapshotBackend: WidgetSnapshotBackend {
    let suiteIdentifier: String
    private let makeSuite: @Sendable (String) -> UserDefaults?
    #if DEBUG
        private let allowDebugStandardFallback: Bool
    #endif

    init(
        suiteIdentifier: String = WidgetAppGroup.suiteIdentifier(),
        makeSuite: @escaping @Sendable (String) -> UserDefaults? = { UserDefaults(suiteName: $0) },
        allowDebugStandardFallback: Bool = false
    ) {
        self.suiteIdentifier = suiteIdentifier
        self.makeSuite = makeSuite
        #if DEBUG
            self.allowDebugStandardFallback = allowDebugStandardFallback
        #else
            _ = allowDebugStandardFallback
        #endif
    }

    func readData(forKey key: String) throws(WidgetSnapshotError) -> Data? {
        try resolveDefaults().data(forKey: key)
    }

    func writeData(_ data: Data, forKey key: String) throws(WidgetSnapshotError) {
        try resolveDefaults().set(data, forKey: key)
    }

    func removeData(forKey key: String) throws(WidgetSnapshotError) {
        try resolveDefaults().removeObject(forKey: key)
    }

    private func resolveDefaults() throws(WidgetSnapshotError) -> UserDefaults {
        if let suite = makeSuite(suiteIdentifier) {
            return suite
        }
        #if DEBUG
            if allowDebugStandardFallback {
                return .standard
            }
        #endif
        throw .appGroupUnavailable(suiteIdentifier)
    }
}

final class InMemoryWidgetSnapshotBackend: WidgetSnapshotBackend, Sendable {
    private struct StorageState: Sendable {
        var entries: [String: Data] = [:]
        var nextWriteError: WidgetSnapshotError?
    }

    private let state = Mutex(StorageState())

    func setNextWriteError(_ error: WidgetSnapshotError?) {
        state.withLock { $0.nextWriteError = error }
    }

    func rawData(forKey key: String) -> Data? {
        state.withLock { $0.entries[key] }
    }

    func setRawData(_ data: Data?, forKey key: String) {
        state.withLock { current in
            if let data {
                current.entries[key] = data
            } else {
                current.entries.removeValue(forKey: key)
            }
        }
    }

    func readData(forKey key: String) throws(WidgetSnapshotError) -> Data? {
        state.withLock { $0.entries[key] }
    }

    func writeData(_ data: Data, forKey key: String) throws(WidgetSnapshotError) {
        try state.withLock { current throws(WidgetSnapshotError) in
            if let error = current.nextWriteError {
                current.nextWriteError = nil
                throw error
            }
            current.entries[key] = data
        }
    }

    func removeData(forKey key: String) throws(WidgetSnapshotError) {
        state.withLock { _ = $0.entries.removeValue(forKey: key) }
    }
}

struct WidgetSnapshotStore: Sendable {
    static let storageKey = "uk.co.comonad.vetro.widget.snapshot.v1"

    let backend: any WidgetSnapshotBackend
    let storageKey: String

    init(
        backend: any WidgetSnapshotBackend = AppGroupWidgetSnapshotBackend(),
        storageKey: String = WidgetSnapshotStore.storageKey
    ) {
        self.backend = backend
        self.storageKey = storageKey
    }

    func load() throws(WidgetSnapshotError) -> WidgetSnapshotPayload {
        guard let rawData = try backend.readData(forKey: storageKey) else {
            return .empty
        }
        guard rawData.count <= WidgetSnapshotPayload.maxPayloadBytes else {
            throw .payloadTooLarge(
                maxBytes: WidgetSnapshotPayload.maxPayloadBytes,
                actualBytes: rawData.count
            )
        }
        let decoded: WidgetSnapshotPayload
        do {
            decoded = try JSONDecoder().decode(WidgetSnapshotPayload.self, from: rawData)
        } catch {
            throw .corruptPayload("Widget snapshot JSON failed to decode.")
        }
        try validate(decoded)
        return decoded
    }

    func loadRecovering() -> WidgetSnapshotPayload {
        do {
            return try load()
        } catch {
            return .empty
        }
    }

    func save(_ payload: WidgetSnapshotPayload) throws(WidgetSnapshotError) {
        try validate(payload)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded: Data
        do {
            encoded = try encoder.encode(payload)
        } catch {
            throw .writeFailed("Widget snapshot JSON failed to encode.")
        }
        guard encoded.count <= WidgetSnapshotPayload.maxPayloadBytes else {
            throw .payloadTooLarge(
                maxBytes: WidgetSnapshotPayload.maxPayloadBytes,
                actualBytes: encoded.count
            )
        }
        try backend.writeData(encoded, forKey: storageKey)
    }

    func syncWidgetSnapshots(
        hosts: [WidgetHostSnapshot],
        groups: [WidgetGroupSnapshot],
        nowUnixSeconds: Int64
    ) throws(WidgetSnapshotError) {
        let payload = WidgetSnapshotPayload(
            schemaVersion: WidgetSnapshotPayload.currentSchemaVersion,
            hosts: hosts,
            groups: groups,
            updatedAtUnixSeconds: nowUnixSeconds
        )
        try save(payload)
    }

    func updatePowerStateSnapshot(
        hostID: UUID,
        powerState: WidgetHostPowerState,
        nowUnixSeconds: Int64
    ) throws(WidgetSnapshotError) {
        let current = try load()
        guard current.hosts.contains(where: { $0.id == hostID }) else {
            return
        }
        let updatedHosts = current.hosts.map { host in
            guard host.id == hostID else {
                return host
            }
            return WidgetHostSnapshot(
                id: host.id,
                displayName: host.displayName,
                groupID: host.groupID,
                groupName: host.groupName,
                powerState: powerState,
                lastConnectedAtUnixSeconds: host.lastConnectedAtUnixSeconds,
                updatedAtUnixSeconds: nowUnixSeconds,
                powerStateUpdatedAtUnixSeconds: powerState == .unknown ? nil : nowUnixSeconds,
                kind: host.kind
            )
        }
        let bounded = WidgetSnapshotPayload.boundedForStorage(
            hosts: updatedHosts,
            groups: current.groups,
            nowUnixSeconds: nowUnixSeconds
        )
        try save(bounded)
    }

    func removeHost(id: UUID, nowUnixSeconds: Int64) throws(WidgetSnapshotError) {
        let current = try load()
        let remainingHosts = current.hosts.filter { $0.id != id }
        let updatedGroups = current.groups.map { group in
            WidgetGroupSnapshot(
                id: group.id,
                name: group.name,
                hostCount: remainingHosts.count { $0.groupID == group.id },
                updatedAtUnixSeconds: nowUnixSeconds
            )
        }
        try syncWidgetSnapshots(
            hosts: remainingHosts,
            groups: updatedGroups,
            nowUnixSeconds: nowUnixSeconds
        )
    }

    func clear() throws(WidgetSnapshotError) {
        try backend.removeData(forKey: storageKey)
    }

    private func validate(_ payload: WidgetSnapshotPayload) throws(WidgetSnapshotError) {
        guard payload.schemaVersion == WidgetSnapshotPayload.currentSchemaVersion else {
            throw .unsupportedSchemaVersion(payload.schemaVersion)
        }
        guard payload.hosts.count <= WidgetSnapshotPayload.maxHostCount else {
            throw .tooManyHosts(
                max: WidgetSnapshotPayload.maxHostCount,
                actual: payload.hosts.count
            )
        }
        guard payload.groups.count <= WidgetSnapshotPayload.maxGroupCount else {
            throw .tooManyGroups(
                max: WidgetSnapshotPayload.maxGroupCount,
                actual: payload.groups.count
            )
        }
        let uniqueHostIDs = Set(payload.hosts.map(\.id))
        guard uniqueHostIDs.count == payload.hosts.count else {
            throw .corruptPayload("Widget snapshot contains duplicate host IDs.")
        }
        let uniqueGroupIDs = Set(payload.groups.map(\.id))
        guard uniqueGroupIDs.count == payload.groups.count else {
            throw .corruptPayload("Widget snapshot contains duplicate group IDs.")
        }
    }
}
