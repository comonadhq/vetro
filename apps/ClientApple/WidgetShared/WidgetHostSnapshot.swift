import CryptoKit
import Foundation

enum WidgetHostPowerState: String, Codable, Equatable, Hashable, Sendable {
    case unknown
    case awake
    case asleep
    case locked
}

struct WidgetHostSnapshot: Codable, Equatable, Hashable, Identifiable, Sendable {
    static let idDomainSeparator = "vetro.widget.host.id.v1"
    static let powerStateStalenessSeconds: Int64 = 300

    let id: UUID
    let displayName: String
    let groupID: UUID?
    let groupName: String?
    let powerState: WidgetHostPowerState
    let lastConnectedAtUnixSeconds: Int64?
    let updatedAtUnixSeconds: Int64
    let powerStateUpdatedAtUnixSeconds: Int64?
    let kind: MacDeviceKind?

    init(
        id: UUID,
        displayName: String,
        groupID: UUID?,
        groupName: String?,
        powerState: WidgetHostPowerState,
        lastConnectedAtUnixSeconds: Int64?,
        updatedAtUnixSeconds: Int64,
        powerStateUpdatedAtUnixSeconds: Int64? = nil,
        kind: MacDeviceKind? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.groupID = groupID
        self.groupName = groupName
        self.powerState = powerState
        self.lastConnectedAtUnixSeconds = lastConnectedAtUnixSeconds
        self.updatedAtUnixSeconds = updatedAtUnixSeconds
        self.powerStateUpdatedAtUnixSeconds = powerStateUpdatedAtUnixSeconds
        self.kind = kind
    }

    var effectivePowerStateUpdatedAtUnixSeconds: Int64? {
        guard powerState != .unknown else {
            return nil
        }
        return powerStateUpdatedAtUnixSeconds ?? updatedAtUnixSeconds
    }

    func isPowerStateStale(atUnixSeconds now: Int64) -> Bool {
        guard let recordedAt = effectivePowerStateUpdatedAtUnixSeconds else {
            return false
        }
        return now - recordedAt >= Self.powerStateStalenessSeconds
    }

    func powerStateStaleDate() -> Date? {
        guard let recordedAt = effectivePowerStateUpdatedAtUnixSeconds else {
            return nil
        }
        return Date(timeIntervalSince1970: TimeInterval(recordedAt + Self.powerStateStalenessSeconds))
    }

    static func stableHostID(forPublicKeyHex publicKeyHex: String) -> UUID {
        let normalized = publicKeyHex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        var material = Data(idDomainSeparator.utf8)
        material.append(0x00)
        material.append(contentsOf: normalized.utf8)
        let digest = Array(SHA256.hash(data: material))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuidBytes: uuid_t = (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: uuidBytes)
    }
}

struct WidgetHostTimelineSpec: Equatable, Sendable {
    let date: Date
    let primaryHost: WidgetHostSnapshot?
    let powerTargetHost: WidgetHostSnapshot?
    let hosts: [WidgetHostSnapshot]
    let isConfiguredHostMissing: Bool
}

enum WidgetHostTimelineBuilder {
    static func makeEntries(
        payload: WidgetSnapshotPayload,
        selectedID: UUID?,
        now: Date,
        calendar: Calendar = .current
    ) -> [WidgetHostTimelineSpec] {
        let selected = payload.resolveConfiguredHost(selectedID: selectedID)
        let powerTarget = payload.resolveWidgetPowerHost(selectedID: selectedID)
        let mediumHosts = payload.resolveMediumWidgetHosts(selectedID: selectedID, limit: 4)
        let isMissing = selectedID != nil && selected == nil

        var visibleHosts = mediumHosts
        if let selected, !visibleHosts.contains(where: { $0.id == selected.id }) {
            visibleHosts.insert(selected, at: 0)
        }
        let staleDates = visibleHosts.compactMap { $0.powerStateStaleDate() }
        let midnight = staleDates.isEmpty ? nil : calendar.midnight(after: now)
        let later = Set(staleDates + [midnight].compactMap(\.self)).filter { $0 > now }
        return ([now] + later.sorted()).map { entryDate in
            WidgetHostTimelineSpec(
                date: entryDate,
                primaryHost: selected,
                powerTargetHost: powerTarget,
                hosts: mediumHosts,
                isConfiguredHostMissing: isMissing
            )
        }
    }
}

enum WidgetPowerStatusCopy {
    static func homeScreenBadge(
        for host: WidgetHostSnapshot,
        at date: Date,
        locale: Locale = .current,
        calendar: Calendar = .current
    ) -> String? {
        guard let word = word(of: host.powerState),
              let recordedAt = host.effectivePowerStateUpdatedAtUnixSeconds
        else {
            return nil
        }
        guard host.isPowerStateStale(atUnixSeconds: Int64(date.timeIntervalSince1970)) else {
            return word
        }
        let time = WidgetMacNumbers.time(ofUnixSeconds: recordedAt, at: date, locale: locale, calendar: calendar)
        return "\(word) · \(time)"
    }

    private static func word(of state: WidgetHostPowerState) -> String? {
        switch state {
        case .awake: String(localized: "Ready")
        case .locked: String(localized: "Locked")
        case .asleep: String(localized: "Asleep")
        case .unknown: nil
        }
    }
}

struct WidgetGroupSnapshot: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let hostCount: Int
    let updatedAtUnixSeconds: Int64
}

struct WidgetSnapshotPayload: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let maxHostCount = 64
    static let maxGroupCount = 64
    static let maxPayloadBytes = 65536
    static let maxDisplayNameBytes = 128
    static let maxGroupNameBytes = 128

    let schemaVersion: Int
    let hosts: [WidgetHostSnapshot]
    let groups: [WidgetGroupSnapshot]
    let updatedAtUnixSeconds: Int64

    static let empty = WidgetSnapshotPayload(
        schemaVersion: currentSchemaVersion,
        hosts: [],
        groups: [],
        updatedAtUnixSeconds: 0
    )

    init(
        schemaVersion: Int = WidgetSnapshotPayload.currentSchemaVersion,
        hosts: [WidgetHostSnapshot],
        groups: [WidgetGroupSnapshot],
        updatedAtUnixSeconds: Int64
    ) {
        self.schemaVersion = schemaVersion
        self.hosts = hosts
        self.groups = groups
        self.updatedAtUnixSeconds = updatedAtUnixSeconds
    }

    func host(withID id: UUID) -> WidgetHostSnapshot? {
        hosts.first { $0.id == id }
    }

    func resolveConfiguredHost(selectedID: UUID?) -> WidgetHostSnapshot? {
        if let selectedID {
            return host(withID: selectedID)
        }
        return hosts.first
    }

    func resolveExplicitHost(selectedID: UUID?) -> WidgetHostSnapshot? {
        guard let selectedID else {
            return nil
        }
        return host(withID: selectedID)
    }

    func resolveWidgetPowerHost(selectedID: UUID?) -> WidgetHostSnapshot? {
        if let selectedID {
            return host(withID: selectedID)
        }
        return hosts.count == 1 ? hosts.first : nil
    }

    func resolveMediumWidgetHosts(selectedID: UUID?, limit: Int = 4) -> [WidgetHostSnapshot] {
        guard limit > 0 else {
            return []
        }
        guard let selectedID else {
            return Array(hosts.prefix(limit))
        }
        guard let selected = host(withID: selectedID) else {
            return []
        }
        let others = hosts.filter { $0.id != selectedID }
        return [selected] + Array(others.prefix(limit - 1))
    }

    func group(withID id: UUID) -> WidgetGroupSnapshot? {
        groups.first { $0.id == id }
    }

    func hosts(inGroupID id: UUID) -> [WidgetHostSnapshot] {
        hosts.filter { $0.groupID == id }
    }

    static func truncateUTF8(_ value: String, maxBytes: Int) -> String {
        guard value.utf8.count > maxBytes else {
            return value
        }
        var result = ""
        var usedBytes = 0
        for scalar in value.unicodeScalars {
            let scalarLength = scalar.utf8.count
            if usedBytes + scalarLength > maxBytes {
                break
            }
            result.unicodeScalars.append(scalar)
            usedBytes += scalarLength
        }
        return result
    }

    static func boundedForStorage(
        hosts: [WidgetHostSnapshot],
        groups: [WidgetGroupSnapshot],
        nowUnixSeconds: Int64
    ) -> WidgetSnapshotPayload {
        var trimmedHosts = Array(hosts.prefix(maxHostCount)).map { host in
            WidgetHostSnapshot(
                id: host.id,
                displayName: truncateUTF8(host.displayName, maxBytes: maxDisplayNameBytes),
                groupID: host.groupID,
                groupName: host.groupName.map { truncateUTF8($0, maxBytes: maxGroupNameBytes) },
                powerState: host.powerState,
                lastConnectedAtUnixSeconds: host.lastConnectedAtUnixSeconds,
                updatedAtUnixSeconds: host.updatedAtUnixSeconds,
                powerStateUpdatedAtUnixSeconds: host.powerStateUpdatedAtUnixSeconds,
                kind: host.kind
            )
        }
        var trimmedGroups = Array(groups.prefix(maxGroupCount)).map { group in
            WidgetGroupSnapshot(
                id: group.id,
                name: truncateUTF8(group.name, maxBytes: maxGroupNameBytes),
                hostCount: group.hostCount,
                updatedAtUnixSeconds: group.updatedAtUnixSeconds
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        while true {
            let candidate = WidgetSnapshotPayload(
                schemaVersion: currentSchemaVersion,
                hosts: trimmedHosts,
                groups: trimmedGroups,
                updatedAtUnixSeconds: nowUnixSeconds
            )
            if let data = try? encoder.encode(candidate), data.count <= maxPayloadBytes {
                return candidate
            }
            if !trimmedGroups.isEmpty {
                trimmedGroups.removeLast()
            } else if !trimmedHosts.isEmpty {
                trimmedHosts.removeLast()
            } else {
                return WidgetSnapshotPayload(
                    schemaVersion: currentSchemaVersion,
                    hosts: [],
                    groups: [],
                    updatedAtUnixSeconds: nowUnixSeconds
                )
            }
        }
    }
}
