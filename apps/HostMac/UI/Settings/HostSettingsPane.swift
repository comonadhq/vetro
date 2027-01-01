import Foundation

enum HostSettingsSearchResult: Equatable, Sendable {
    case panes([HostSettingsPane])
    case found(panes: [HostSettingsPane], functions: [HostFunction])
    case noMatch(String)
}

enum HostSettingsPane: String, CaseIterable, Identifiable, Sendable {
    case remoteAccess
    case devices
    case ask
    case approvals
    case general
    case permissions

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .remoteAccess: "Remote Access"
        case .devices: "Devices"
        case .ask: "Ask"
        case .approvals: "Approvals"
        case .general: "General"
        case .permissions: "Permissions"
        }
    }

    var systemImage: String {
        switch self {
        case .remoteAccess: "network"
        case .devices: "ipad.and.iphone"
        case .ask: "sparkle.magnifyingglass"
        case .approvals: "checkmark.shield"
        case .general: "gearshape"
        case .permissions: "hand.raised"
        }
    }

    var tint: KitTint {
        switch self {
        case .remoteAccess: .blue
        case .devices: .indigo
        case .ask: .purple
        case .approvals: .blue
        case .general: .gray
        case .permissions: .gray
        }
    }

    var explainsConnectSteps: Bool { self != .permissions }

    var connectSteps: Set<HostConnectStep> {
        switch self {
        case .remoteAccess:
            [
                .startSharing, .renewTailscale, .retryTailscale, .signInToTailscaleAgain, .openAdminConsole,
                .openLocalNetwork
            ]
        case .devices: [.pairDevice]
        case .ask, .approvals: []
        case .general: [.openLoginItems]
        case .permissions:
            [
                .allowScreenRecording, .openScreenRecording, .checkScreen, .askForScreenAgain, .restartVetro,
                .openAccessibility, .openLocalNetwork
            ]
        }
    }

    static func search(_ query: String, leavingOut missing: [HostFunction] = []) -> HostSettingsSearchResult {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return .panes(allCases)
        }
        let panes = allCases.filter { $0.title.localizedStandardContains(needle) }
        let functions = HostFunction.matching(needle, leavingOut: missing)
        guard !panes.isEmpty || !functions.isEmpty else {
            return .noMatch("No Results for “\(needle)”")
        }
        return .found(panes: panes, functions: functions)
    }
}
