import CoreProtocol
import Foundation
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("A Held Button on the Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostHeldButtonTests {
    @Test("A lift does not wait for the answer to a ping on a full connection [control:host-lift-before-pong]")
    func liftDoesNotWaitForThePong() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        try await withFullConnection(of: harness) { lift in
            try await lift()
        }
    }

    @Test("On a full connection, only the newest answer to a ping waits [control:host-pong-newest]")
    func onlyTheNewestPongWaits() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        try await withFullConnection(of: harness) { lift in
            try await harness.send(.ping(timestampMs: 2))
            try await harness.send(.ping(timestampMs: 3))
            try await lift()
        }
        var pongs: [UInt64] = []
        while pongs.last != 3 {
            if case let .pong(timestampMs) = try await harness.nextControlMessage() {
                pongs.append(timestampMs)
            }
        }
        #expect(pongs == [1, 3])
    }

    private func start() async throws -> BiometricUnlockTestHarness {
        try await BiometricUnlockTestHarness.start(initialScreenLocked: false, expectedPasswordToUnlock: nil)
    }

    private func withFullConnection(
        of harness: BiometricUnlockTestHarness,
        _ body: @MainActor (_ lift: () async throws -> Void) async throws -> Void
    ) async throws {
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        let arbiter = try #require(harness.controller.sessionArbiter)
        try await sendButton(isDown: true, revision: revision, on: harness)
        try await waitUntilMain { buttons(of: harness) == [true] }
        let fullConnection = HostBoundedPauseGate()
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            await fullConnection.pauseOnce()
            try await proceed()
        }
        try await fullConnection.releasingOnExit {
            try await harness.send(.ping(timestampMs: 1))
            #expect(await fullConnection.waitUntilEntered())
            try await body {
                try await sendButton(isDown: false, revision: revision, on: harness)
                try await waitUntilMain { buttons(of: harness) == [true, false] }
            }
        }
    }

    private func buttons(of harness: BiometricUnlockTestHarness) -> [Bool] {
        harness.injector.recordedActions().compactMap { action in
            if case let .mouseButton(press) = action { press.isDown } else { nil }
        }
    }

    private func sendButton(
        isDown: Bool,
        revision: UInt64,
        on harness: BiometricUnlockTestHarness
    ) async throws {
        let press = InputEvent.pointerButton(button: .left, isDown: isDown, normalizedX: 0.5, normalizedY: 0.5)
        let input = try SurfaceInput(surfaceRevision: revision, event: press).encode()
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: input))
    }
}
