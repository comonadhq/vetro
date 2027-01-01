import Foundation
import Synchronization
import Testing
@testable import VetroHost

@Suite("Late answers about the screen", .timeLimit(.minutes(1)))
@MainActor
struct HostScreenLateAnswerTests {
    @Test(
        "A late refusal never replaces a newer picture, and it counts when there is none [control:host-screen-late]",
        arguments: [ScreenCheckResult.worked, .failed]
    )
    func lateRefusalNeverReplacesANewerPicture(newer: ScreenCheckResult) async throws {
        let gate = HostTestPauseGate()
        let checks = Mutex(0)
        let settings = HostSharingSettings.inMemory(wish: .on)
        let host = makeHost(settings: settings) {
            let number = checks.withLock { count in
                count += 1
                return count
            }
            guard number == 1 else {
                return newer
            }
            await gate.pauseOnce()
            return .refused
        }
        host.sharing.screenServices.checkTime = .milliseconds(20)
        host.macPromptFinder = MutablePromptBox(nil)
        await host.recheckPermissions()
        let first = Task { await host.checkScreen() }
        await gate.waitUntilPaused()
        try await waitUntilMain { host.sharing.screenCheck == .failed }
        await host.checkScreen()
        let shown = host.sharing.screen

        await gate.release()
        await first.value
        let expected = newer == .worked ? shown : .refused
        #expect((shown.proof != nil) == (newer == .worked))
        #expect(host.sharing.screen == expected)
        let afterARestart = makeHost(settings: settings) { .failed }
        afterARestart.readScreenSwitch()
        #expect(afterARestart.sharing.screen == expected)
    }

    private func makeHost(
        settings: HostSharingSettings,
        take: @escaping @Sendable () async -> ScreenCheckResult
    ) -> HostSessionController {
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            sharingSettings: settings,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true)
        )
        host.sharing.screenServices = HostScreenServices(
            check: ScreenAccessCheck(take: take),
            place: ScreenProof.sample.place
        )
        return host
    }
}
