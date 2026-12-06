import SwiftUI
@testable import VetroHost

enum MenuBarFixture: View {
    case idle
    case sharing

    var body: some View {
        MenuBarScreen(fixture: self)
    }

    @MainActor
    fileprivate func makeHost() -> HostSessionController {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        switch self {
        case .idle:
            host.accessibilityBannerMessage =
                "Accessibility permission is missing. Vetro Host is in forced view-only mode."
            host.isForcedViewOnly = true
            host.isViewOnly = true
        case .sharing:
            host.activePeerName = "iPhone 17 Pro"
            host.activeTransportKind = .tailscaleDirect
            host.isSharingBadgeVisible = true
            host.activeShortAuthenticationString = "482-913"
        }
        return host
    }
}

private struct MenuBarScreen: View {
    @State private var host: HostSessionController

    init(fixture: MenuBarFixture) {
        _host = State(initialValue: fixture.makeHost())
    }

    var body: some View {
        HostMenuBarView(controller: host, version: "1.0.0 (10000999)", settingsRoute: .constant(.remoteAccess))
    }
}
