import CoreProtocol
import Foundation
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("Answers that Wait on the Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostNewestAnswerTests {
    @Test(
        "On a full connection, one answer of each kind is on its way and one waits [control:host-newest-answer]",
        arguments: 0 ..< 5
    )
    func onlyTheNewestAnswerWaits(answer: Int) async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let sessionID = try #require(harness.controller.activeSessionID)
        let arbiter = try #require(harness.controller.sessionArbiter)
        let kinds = [\SessionAnswers.pongs, \.lifts, \.simulatorStates, \.microphoneLists, \.fieldLeaves]
        let send = { (kind: Int, number: UInt64) in
            harness.controller.sendNewest(
                .pong(timestampMs: number), of: kinds[kind], sessionID: sessionID, on: arbiter
            )
        }
        try await withFullConnection(of: harness) { isFull in
            send(answer, 1)
            #expect(await isFull())
            for number in UInt64(2) ... 5 {
                send(answer, number)
            }
            for other in kinds.indices where other != answer {
                send(other, UInt64(other + 10))
            }
        }
        try await waitUntilMain {
            kinds.allSatisfy { !harness.controller.answers[keyPath: $0].isRunning }
        }
        try await harness.send(.ping(timestampMs: 99))
        var numbers: [UInt64] = []
        while numbers.last != 99 {
            if case let .pong(number) = try await harness.nextControlMessage() {
                numbers.append(number)
            }
        }
        #expect(numbers.filter { $0 < 10 } == [1, 5])
        #expect(numbers.count { (10 ..< 20).contains($0) } == kinds.count - 1)
    }

    @Test("A phone that reads nothing gets at most two messages of a lift [control:host-let-go-newest]")
    func liftsDoNotFillTheConnection() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        let sessionID = try #require(harness.controller.activeSessionID)
        try await withFullConnection(of: harness) { isFull in
            for number in 1 ... 4 {
                let key = InputEvent.key(scancode: 13, isDown: true, modifiers: [])
                let input = try SurfaceInput(surfaceRevision: revision, event: key).encode()
                try await harness.client.sendFrame(WireFrame(channel: .input, payload: input))
                try await waitUntilMain { presses(of: harness) == number }
                await harness.controller.letGo(of: sessionID)
                #expect(await isFull())
            }
        }
        try await waitUntilMain { !harness.controller.answers.lifts.isRunning }
        try await harness.send(.ping(timestampMs: 7))
        try await harness.awaitPong(timestampMs: 7)
        let messages = harness.capturedWirePayloads().compactMap { try? ControlMessage.decode($0) }
        #expect(messages.count { $0 == .device(.letGo) } == 2)
    }

    @Test("The next Session does not wait for the answers of the last one [control:host-answers-session]")
    func nextSessionHasItsOwnAnswers() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        let controller = harness.controller
        let answers = controller.answers
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)
        try await withFullConnection(of: harness) { isFull in
            controller.sendNewest(.pong(timestampMs: 1), of: \.pongs, sessionID: sessionID, on: arbiter)
            #expect(await isFull())
            #expect(answers.pongs.isRunning)
            await harness.client.close()
            try await waitUntilMain { controller.activeSessionID == nil }
            #expect(controller.answers !== answers)
            #expect(!controller.answers.pongs.isRunning)
        }
    }

    private func start() async throws -> BiometricUnlockTestHarness {
        try await BiometricUnlockTestHarness.start(initialScreenLocked: false, expectedPasswordToUnlock: nil)
    }

    private func presses(of harness: BiometricUnlockTestHarness) -> Int {
        harness.injector.recordedActions().count { action in
            if case .key(scancode: 13, isDown: true, _) = action { true } else { false }
        }
    }
}

@MainActor
func withFullConnection(
    of harness: BiometricUnlockTestHarness,
    _ body: @MainActor (_ isFull: () async -> Bool) async throws -> Void
) async throws {
    let arbiter = try #require(harness.controller.sessionArbiter)
    let gate = HostBoundedPauseGate()
    await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
        await gate.pauseOnce()
        try await proceed()
    }
    try await gate.releasingOnExit {
        try await body { await gate.waitUntilEntered() }
    }
}
