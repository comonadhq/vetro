import Foundation

enum HostSettingsSearchResult: Equatable, Sendable {
    case panes([HostSettingsPane])
    case noMatch(String)
}

enum HostSettingsPane: String, CaseIterable, Identifiable, Sendable {
    case remoteAccess
    case devices
    case general
    case permissions

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .remoteAccess: "Remote Access"
        case .devices: "Devices"
        case .general: "General"
        case .permissions: "Permissions"
        }
    }

    var systemImage: String {
        switch self {
        case .remoteAccess: "network"
        case .devices: "ipad.and.iphone"
        case .general: "gearshape"
        case .permissions: "hand.raised"
        }
    }

    var tint: KitTint {
        switch self {
        case .remoteAccess: .blue
        case .devices: .indigo
        case .general: .gray
        case .permissions: .orange
        }
    }

    var connectSteps: Set<HostConnectStep> {
        switch self {
        case .remoteAccess: [.startSharing]
        case .devices: []
        case .general: [.openLoginItems]
        case .permissions: [.openScreenRecording, .openAccessibility]
        }
    }

    private var keywords: [String] {
        switch self {
        case .remoteAccess:
            ["Tailscale", "Tailnet", "Remote Address", "Pairing", "QR Code", "Sign In", "Sharing", "Cloudflare"]
        case .devices:
            ["Paired Devices", "iPhone", "iPad", "Revoke"]
        case .general:
            [
                "Updates",
                "Check Now",
                "Beta",
                "Start With the Mac",
                "Version",
                "Licenses",
                "Licences",
                "Third-Party",
                "Notices",
                "Open Source",
                "Sparkle"
            ]
        case .permissions:
            [
                "Screen Recording",
                "Accessibility",
                "App Management",
                "Privacy",
                "Shortcuts",
                "Gestures",
                "Mission Control",
                "Spaces"
            ]
        }
    }

    static func search(_ query: String) -> HostSettingsSearchResult {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return .panes(allCases)
        }
        let matches = allCases.filter { pane in
            ([pane.title] + pane.keywords).contains { $0.localizedStandardContains(needle) }
        }
        return matches.isEmpty ? .noMatch("No Results for “\(needle)”") : .panes(matches)
    }
}
