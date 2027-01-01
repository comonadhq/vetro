import AppKit
import SwiftUI
import Synchronization
import Testing
@testable import VetroHost

@Suite("The look of the setup page", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostSetupLookTests {
    @Test(
        "The page looks by itself one time after the click, also when a question ends it [control:host-setup-look]",
        arguments: [true, false]
    )
    func pageLooksByItselfOneTime(isDue: Bool) async throws {
        let settings = HostSharingSettings.inMemory()
        settings.setIsScreenCheckDue(isDue)
        let host = makeRemoteSetupHost(hostTailnet: nil, sharingSettings: settings)
        let gate = HostTestPauseGate()
        let looks = Mutex(0)
        host.sharing.screen = .switchOn
        host.macPromptFinder = ScriptedPrompts(first: nil, later: .aboutTheScreen)
        host.sharing.screenServices = HostScreenServices(
            check: ScreenAccessCheck {
                looks.withLock { $0 += 1 }
                await gate.pauseOnce()
                return .failed
            },
            questionTime: .milliseconds(5)
        )
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: HostSetupView.size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: HostSetupView(controller: host, lifecycleStore: makeTestLifecycleStore())
        )
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        if isDue {
            try await waitUntilMain { host.setupPage == .showScreen(.asking(wasRefused: false)) }
            await gate.release()
            try await waitUntilMain { host.setupPage == .showScreen(.switchOn) }
            #expect(host.sharing.screenCheck == .failed)
        }
        try await Task.sleep(for: .milliseconds(600))
        #expect(looks.withLock { $0 } == (isDue ? 1 : 0))
    }
}
