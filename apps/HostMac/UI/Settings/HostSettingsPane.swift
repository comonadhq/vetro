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

    private var keywords: [String] {
        switch self {
        case .remoteAccess:
            ["Tailscale", "Tailnet", "Remote Address", "Pairing", "QR Code", "Sign In", "Hosting", "Cloudflare"]
        case .devices:
            ["Paired Devices", "iPhone", "iPad", "Revoke"]
        case .general:
            [
                "Updates",
                "Check Now",
                "Beta",
                "Launch at Startup",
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

    @MainActor
    static func firstLaunchPane(
        for controller: HostSessionController,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userDefaults: UserDefaults = .standard
    ) -> HostSettingsPane? {
        HostAppBootstrap.claimFirstLaunchRemoteSetup(
            for: controller,
            environment: environment,
            userDefaults: userDefaults
        ) ? .remoteAccess : nil
    }
}
