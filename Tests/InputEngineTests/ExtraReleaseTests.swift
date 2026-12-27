import CoreProtocol
import InputEngine
import Testing

@Suite("A release for a button that is not down")
struct ExtraReleaseTests {
    @Test("A release for a button that is not down gives the Mac nothing [control:host-release-once]")
    func extraReleaseDoesNothing() async throws {
        let mac = FakeMac()
        let engine = InputEngine(injector: mac, permissionChecker: mac, sessionSecurityChecker: mac)
        let phase = SessionPhase.active(peerID: "phone", inputEnabled: true, activeDisplayID: 1)
        for isDown in [true, false] {
            try await engine.handleInput(press(isDown: isDown), sessionPhase: phase)
        }
        let count = await engine.injectedActionCount
        try await engine.handleInput(press(isDown: false), sessionPhase: phase)
        #expect(await engine.injectedActionCount == count)
    }

    private func press(isDown: Bool) -> InputEvent {
        .pointerButton(button: .left, isDown: isDown, normalizedX: 0.5, normalizedY: 0.5)
    }
}
