import AppIntents
import Foundation

struct WidgetGroupEntity: AppEntity, Equatable, Hashable, Sendable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Device Group")
    static let defaultQuery = WidgetGroupEntityQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "folder"))
    }

    init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    init(snapshot: WidgetGroupSnapshot) {
        id = snapshot.id
        name = snapshot.name
    }
}

struct WidgetGroupEntityQuery: EntityStringQuery, Sendable {
    func entities(for identifiers: [UUID]) async throws -> [WidgetGroupEntity] {
        let wanted = Set(identifiers)
        let payload = WidgetSnapshotStoreRegistry.activeStore().loadRecovering()
        return payload.groups
            .filter { wanted.contains($0.id) }
            .map(WidgetGroupEntity.init(snapshot:))
    }

    func entities(matching string: String) async throws -> [WidgetGroupEntity] {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = WidgetSnapshotStoreRegistry.activeStore().loadRecovering()
        guard !trimmed.isEmpty else {
            return payload.groups.map(WidgetGroupEntity.init(snapshot:))
        }
        return payload.groups
            .filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
            .map(WidgetGroupEntity.init(snapshot:))
    }

    func suggestedEntities() async throws -> [WidgetGroupEntity] {
        WidgetSnapshotStoreRegistry.activeStore()
            .loadRecovering()
            .groups
            .map(WidgetGroupEntity.init(snapshot:))
    }
}

struct ConnectToMacIntent: AppIntent {
    static let title: LocalizedStringResource = "Connect to Mac"
    static let description = IntentDescription("Open Vetro and connect to a paired Mac.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Mac")
    var mac: WidgetHostEntity

    init() {}

    init(mac: WidgetHostEntity) {
        self.mac = mac
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await OSSurfaceLaunchDispatch.submit(target: .host(mac.id), source: .appIntent)
        return .result()
    }
}

struct ConnectToGroupIntent: AppIntent {
    static let title: LocalizedStringResource = "Connect to Device Group"
    static let description = IntentDescription("Open Vetro for a paired Device Group.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Device Group")
    var group: WidgetGroupEntity

    init() {}

    init(group: WidgetGroupEntity) {
        self.group = group
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await OSSurfaceLaunchDispatch.submit(target: .group(group.id), source: .appIntent)
        return .result()
    }
}

struct VetroAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ConnectToMacIntent(),
            phrases: [
                "Connect to \(\.$mac) in \(.applicationName)",
                "Open \(\.$mac) with \(.applicationName)"
            ],
            shortTitle: "Connect to Mac",
            systemImageName: "desktopcomputer"
        )
        AppShortcut(
            intent: ConnectToGroupIntent(),
            phrases: [
                "Connect to \(\.$group) in \(.applicationName)",
                "Open \(\.$group) with \(.applicationName)"
            ],
            shortTitle: "Connect to Group",
            systemImageName: "folder"
        )
    }
}
