import CoreProtocol
import Foundation
import InputEngine
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("A silent phone on the Mac", .timeLimit(.minutes(1)))
@MainActor
struct HostSilentPhoneTests {
    @Test(
        "After 2 seconds with no sign, the held key and button go up, and the Session stays [control:host-hold-silent]"
    )
    func silentPhoneHoldsNothing() async throws {
        let mac = try await BiometricUnlockTestHarness.start(initialScreenLocked: false, expectedPasswordToUnlock: nil)
        defer { Task { await mac.stop() } }
        let arbiter = try #require(mac.controller.sessionArbiter)
        #expect(await arbiter.silenceLimit == .seconds(2))
        await arbiter.watchSilence(after: .milliseconds(50))
        let revision = try await mac.awaitNextSurfaceOutcome().surfaceRevision
        for event in [
            InputEvent.key(scancode: 13, isDown: true, modifiers: []),
            .device(.gameMouse(.button(.left, isDown: true)))
        ] {
            let input = try SurfaceInput(surfaceRevision: revision, event: event)
            try await mac.client.sendFrame(WireFrame(channel: .input, payload: input.encode()))
        }
        try await mac.send(.device(.holding(true)))
        let sessionID = mac.controller.activeSessionID
        while mac.injector.recordedActions().filter(isLift).count < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await mac.controller.inputEngine.lastReleaseReason == .phoneSilent)
        #expect(await !mac.controller.inputEngine.hasHeldInputs)
        #expect(mac.controller.activeSessionID == sessionID)
        let isTold = try await mac.awaitMessage { $0 == .device(.letGo) ? true : nil }
        #expect(isTold)
        try await mac.send(.ping(timestampMs: 5))
        try await mac.awaitPong(timestampMs: 5)
    }

    private func isLift(_ action: InjectedHIDAction) -> Bool {
        switch action {
        case .key(scancode: 13, isDown: false, _): true
        case let .mouseButton(click): !click.isDown
        default: false
        }
    }
}

private extension HostSessionArbiter {
    func watchSilence(after limit: Duration) {
        silenceLimit = limit
    }
}
