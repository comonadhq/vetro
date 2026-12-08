import SwiftUI
@testable import VetroHost

enum MenuBarFixture: View {
    case idle
    case sharing
    case shortcutWarning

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
            host.accessibilityPermission = .notAllowed
            host.isForcedViewOnly = true
            host.isViewOnly = true
        case .sharing:
            host.activePeerName = "iPhone 17 Pro"
            host.activeTransportKind = .tailscaleDirect
            host.isSharingBadgeVisible = true
            host.activeShortAuthenticationString = "482-913"
        case .shortcutWarning:
            host.accessibilityPermission = .allowed
            host.screenRecordingPermission = .allowed
            host.gestureShortcutCheckResult = HostGestureShortcutChecker.evaluate(
                .success(PaneFixture.sampleShortcutMismatchEntries)
            )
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
        HostMenuBarView(
            controller: host,
            version: HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999").displayString,
            settingsRoute: .constant(.remoteAccess)
        )
    }
}
