import AppIntents
import Foundation
import Synchronization

enum WidgetPrivacyCopy {
    static let genericLockScreenTitle = "Vetro"
    static let genericLockScreenAccessibilityLabel = "Vetro"
    static let genericControlCenterTitle = "Vetro"
    static let genericControlCenterAccessibilityLabel = "Vetro"

    static func lockScreenText(for _: WidgetHostSnapshot?) -> String {
        genericLockScreenTitle
    }

    static func lockScreenAccessibilityLabel(for _: WidgetHostSnapshot?) -> String {
        genericLockScreenAccessibilityLabel
    }

    static func controlCenterText(for _: WidgetHostSnapshot?) -> String {
        genericControlCenterTitle
    }

    static func controlCenterAccessibilityLabel(for _: WidgetHostSnapshot?) -> String {
        genericControlCenterAccessibilityLabel
    }
}

enum WidgetSnapshotStoreRegistry {
    private static let storeOverride = Mutex<WidgetSnapshotStore?>(nil)

    static func setOverride(_ store: WidgetSnapshotStore?) {
        storeOverride.withLock { $0 = store }
    }

    static func activeStore() -> WidgetSnapshotStore {
        storeOverride.withLock { $0 } ?? WidgetSnapshotStore()
    }
}

enum OSSurfaceLaunchDispatch {
    typealias Handler = @MainActor @Sendable (WidgetLaunchTarget, OSSurfaceLaunchSource) async -> Void

    private struct DispatchState: Sendable {
        var handler: Handler?
        var bufferedLaunch: (target: WidgetLaunchTarget, source: OSSurfaceLaunchSource)?
    }

    private static let state = Mutex(DispatchState())

    static func registerHandler(_ handler: Handler?) -> (target: WidgetLaunchTarget, source: OSSurfaceLaunchSource)? {
        state.withLock { current in
            current.handler = handler
            guard handler != nil else {
                return nil
            }
            let buffered = current.bufferedLaunch
            current.bufferedLaunch = nil
            return buffered
        }
    }

    static func clearBufferedLaunch() {
        state.withLock { $0.bufferedLaunch = nil }
    }

    @MainActor
    static func submit(target: WidgetLaunchTarget, source: OSSurfaceLaunchSource) async {
        let handler = state.withLock { current -> Handler? in
            if let existing = current.handler {
                return existing
            }
            current.bufferedLaunch = (target, source)
            return nil
        }
        if let handler {
            await handler(target, source)
        }
    }
}

struct WidgetHostEntity: AppEntity, Equatable, Hashable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Mac")
    static let defaultQuery = WidgetHostEntityQuery()

    let id: UUID
    let displayName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)", image: .init(systemName: "desktopcomputer"))
    }

    init(id: UUID, displayName: String) {
        self.id = id
        self.displayName = displayName
    }

    init(snapshot: WidgetHostSnapshot) {
        id = snapshot.id
        displayName = snapshot.displayName
    }
}

struct WidgetHostEntityQuery: EntityStringQuery, Sendable {
    func entities(for identifiers: [UUID]) async throws -> [WidgetHostEntity] {
        let wanted = Set(identifiers)
        let payload = WidgetSnapshotStoreRegistry.activeStore().loadRecovering()
        return payload.hosts
            .filter { wanted.contains($0.id) }
            .map(WidgetHostEntity.init(snapshot:))
    }

    func entities(matching string: String) async throws -> [WidgetHostEntity] {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = WidgetSnapshotStoreRegistry.activeStore().loadRecovering()
        guard !trimmed.isEmpty else {
            return payload.hosts.map(WidgetHostEntity.init(snapshot:))
        }
        return payload.hosts
            .filter { $0.displayName.localizedCaseInsensitiveContains(trimmed) }
            .map(WidgetHostEntity.init(snapshot:))
    }

    func suggestedEntities() async throws -> [WidgetHostEntity] {
        WidgetSnapshotStoreRegistry.activeStore()
            .loadRecovering()
            .hosts
            .map(WidgetHostEntity.init(snapshot:))
    }
}

struct LaunchVetroControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Connect to Mac"
    static let description = IntentDescription("Open Vetro and connect to a paired Mac from Control Center.")
    static let supportedModes: IntentModes = .foreground
    static let isDiscoverable = false

    @Parameter(title: "Mac")
    var mac: WidgetHostEntity?

    init() {}

    init(mac: WidgetHostEntity?) {
        self.mac = mac
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let mac {
            await OSSurfaceLaunchDispatch.submit(target: .host(mac.id), source: .controlCenter)
        }
        return .result()
    }
}
