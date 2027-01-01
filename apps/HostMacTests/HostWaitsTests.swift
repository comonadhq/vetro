import Testing
@testable import VetroHost

@Suite("The waits of the Mac app that a test makes shorter")
struct HostWaitsTests {
    @Test("The Mac app uses its own pauses, and not the short ones of the tests")
    func usualPauses() {
        #expect(HostWaits() == HostWaits(
            textFocusRead: .milliseconds(80),
            silentAppReads: [.milliseconds(300), .seconds(1), .seconds(3)],
            inputBlockLook: .milliseconds(500),
            openFieldLook: .milliseconds(50),
            phoneLook: .milliseconds(250),
            pairingCodeLook: .seconds(1),
            askLook: .milliseconds(250),
            quitLook: .milliseconds(100),
            displayLook: .milliseconds(100),
            windowReturnPause: .seconds(1),
            teardown: .milliseconds(750)
        ))
    }

    @Test("Ask waits the complete time that its code names")
    func askWaitsTheCompleteTime() async throws {
        let waits = DesktopWaits()
        let time = try await ContinuousClock().measure {
            try await waits.app(.milliseconds(20))
            try await waits.watch(.milliseconds(20))
        }
        #expect(time >= .milliseconds(40))
    }
}
