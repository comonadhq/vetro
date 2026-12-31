import SwiftUI
@testable import VetroHost

enum MenuBarFixture: View {
    case idle
    case ready
    case off
    case noDevice
    case setup
    case lostSignIn
    case sharing
    case shortcutWarning
    case listening

    var body: some View {
        MenuBarScreen(fixture: self)
    }

    @MainActor
    fileprivate func makeHost() -> HostSessionController {
        let host = makeRemoteSetupHost(hostTailnet: nil).sharingForScreens()
        host.isHosting = true
        host.listeningPort = 47800
        switch self {
        case .idle:
            host.accessibilityPermission = .notAllowed
            host.isForcedViewOnly = true
            host.isViewOnly = true
        case .ready:
            break
        case .off:
            host.sharing.wish = .off
            host.isHosting = false
        case .noDevice:
            host.sharing.devices = .loaded(count: 0)
            host.isHosting = false
        case .setup:
            host.sharing.setup.isOpen = true
            host.sharing.wish = .notSet
            host.sharing.devices = .loaded(count: 0)
            host.isHosting = false
            host.sharing.screen = .works(.sample)
        case .lostSignIn:
            host.tailnetSettings.setHasStoredSignIn(true)
            host.remoteSetup.nodeState = .signedOut(.keyExpired)
        case .sharing:
            host.activePeerName = "iPhone 17 Pro"
            host.activeTransportKind = .tailscaleDirect
            host.isSharingBadgeVisible = true
            host.activeShortAuthenticationString = "482-913"
        case .listening:
            host.turnAsk(true)
            host.ask.services.desktop.talk.isOn = true
        case .shortcutWarning:
            host.accessibilityPermission = .allowed
            host.sharing.screen = .works(.sample)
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
            lifecycleStore: makeTestLifecycleStore(),
            settingsRoute: .constant(.remoteAccess)
        )
    }
}
