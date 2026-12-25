import CoreProtocol
import Foundation
import InputEngine
import Testing

@Suite("Silent Phone")
struct SilentPhoneTests {
    private static let phase = SessionPhase.active(peerID: "phone", inputEnabled: true, activeDisplayID: 1)

    @Test("A held button goes up when the signs of life of the phone stop [control:host-silence-release]")
    func silenceReleasesTheButton() async throws {
        let mac = FakeMac()
        let (engine, session) = await makeEngine(mac, limit: .milliseconds(400))
        try await engine.handleInput(press(isDown: true), sessionPhase: Self.phase)
        for _ in 0 ..< 4 {
            await engine.keepHeldButtons(forSession: session)
            try await Task.sleep(for: .milliseconds(150))
        }
        #expect(await engine.heldMouseButtonCount == 1)

        try await waitUntilReleased(engine)
        #expect(await engine.lastReleaseReason == .clientSilent)
        #expect(await engine.releaseInvocationCount == 1)
    }

    @Test("A phone that never gives a sign of life keeps its button [control:host-silence-older-phone]")
    func olderPhoneKeepsTheButton() async throws {
        let (engine, _) = await makeEngine(FakeMac(), limit: .milliseconds(20))
        try await engine.handleInput(press(isDown: true), sessionPhase: Self.phase)
        await engine.keepHeldButtons(forSession: UUID())
        try await Task.sleep(for: .milliseconds(80))
        #expect(await engine.heldMouseButtonCount == 1)
        #expect(await engine.releaseInvocationCount == 0)
    }

    @Test("A new press does not end with the timer of the hold before it [control:host-silence-new-hold]", arguments: [
        true, false
    ])
    func newHoldHasItsOwnTimer(hasLatePing: Bool) async throws {
        let (engine, session) = await makeEngine(FakeMac(), limit: .milliseconds(120))
        try await engine.handleInput(press(isDown: true), sessionPhase: Self.phase)
        await engine.keepHeldButtons(forSession: session)
        try await engine.handleInput(press(isDown: false), sessionPhase: Self.phase)
        if hasLatePing {
            await engine.keepHeldButtons(forSession: session)
        }
        try await engine.handleInput(press(isDown: true), sessionPhase: Self.phase)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await engine.heldMouseButtonCount == 1)
        #expect(await engine.releaseInvocationCount == 0)
    }

    @Test("A release for a button that is not down gives the Mac nothing [control:host-release-once]")
    func extraReleaseDoesNothing() async throws {
        let (engine, _) = await makeEngine(FakeMac(), limit: .seconds(3))
        try await engine.handleInput(press(isDown: true), sessionPhase: Self.phase)
        try await engine.handleInput(press(isDown: false), sessionPhase: Self.phase)
        let count = await engine.injectedActionCount
        try await engine.handleInput(press(isDown: false), sessionPhase: Self.phase)
        #expect(await engine.injectedActionCount == count)
    }

    @Test("After the drop, silence releases no held key")
    func silenceAfterTheDropDoesNothing() async throws {
        let (engine, session) = await makeEngine(FakeMac(), limit: .milliseconds(20))
        try await engine.handleInput(press(isDown: true), sessionPhase: Self.phase)
        await engine.keepHeldButtons(forSession: session)
        try await engine.handleInput(press(isDown: false), sessionPhase: Self.phase)
        try await engine.handleInput(.key(scancode: 6, isDown: true, modifiers: []), sessionPhase: Self.phase)
        try await Task.sleep(for: .milliseconds(80))
        #expect(await engine.heldKeyCount == 1)
        #expect(await engine.releaseInvocationCount == 0)
    }

    private func press(isDown: Bool) -> InputEvent {
        .pointerButton(button: .left, isDown: isDown, normalizedX: 0.5, normalizedY: 0.5)
    }

    private func makeEngine(_ mac: FakeMac, limit: Duration) async -> (engine: InputEngine, session: UUID) {
        let engine = InputEngine(
            injector: mac,
            permissionChecker: mac,
            sessionSecurityChecker: mac,
            silenceLimit: limit
        )
        let session = UUID()
        await engine.activateSession(session, inputEnabled: true)
        return (engine, session)
    }

    private func waitUntilReleased(_ engine: InputEngine) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while await engine.heldMouseButtonCount > 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await engine.heldMouseButtonCount == 0)
    }
}
