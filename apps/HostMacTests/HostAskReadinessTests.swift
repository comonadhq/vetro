import CoreProtocol
import Foundation
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("The phone knows if Ask is on", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostAskReadinessTests {
    @Test("The Mac tells its Ask state at the start and at each change [control:host-ask-readiness]")
    func stateGoesOutAtTheStartAndAtEachChange() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        #expect(try await nextState(harness) == false)

        harness.controller.turnAsk(true)
        #expect(try await nextState(harness) == true)
        harness.controller.turnAsk(false)
        #expect(try await nextState(harness) == false)
    }

    @Test("After quick changes, the last message holds the state of the Mac [control:host-ask-readiness-newest]")
    func lastMessageHoldsTheLastState() async throws {
        let harness = try await start()
        defer { Task { await harness.stop() } }
        #expect(try await nextState(harness) == false)
        for isOn in [true, false, true, false, true] {
            harness.controller.turnAsk(isOn)
        }
        try await waitUntilMain { !harness.controller.answers.askReadiness.isRunning }
        try await harness.send(.ping(timestampMs: 7))
        var states: [Bool] = []
        var isOver = false
        while !isOver {
            switch try await harness.nextControlMessage() {
            case let .askReadiness(isOn): states.append(isOn)
            case .pong(timestampMs: 7): isOver = true
            default: break
            }
        }
        #expect(states.last == true)
        #expect(states.count <= 2)
    }

    @Test("A phone from before this function gets no Ask state [control:host-ask-readiness-older]")
    func olderPhoneGetsNothing() async throws {
        let harness = try await start(sendHello: false)
        defer { Task { await harness.stop() } }
        try await harness.send(.hello(HelloPayload(
            deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline.subtracting(.askReadiness)
        )))
        _ = try await harness.awaitNextSurfaceOutcome()
        harness.controller.turnAsk(true)
        try await waitUntilMain { !harness.controller.answers.askReadiness.isRunning }
        try await harness.send(.ping(timestampMs: 7))
        var hasPong = false
        while !hasPong {
            let message = try await harness.nextControlMessage()
            if case .askReadiness = message { Issue.record("An older phone cannot read this") }
            hasPong = message == .pong(timestampMs: 7)
        }
    }

    private func start(sendHello: Bool = true) async throws -> BiometricUnlockTestHarness {
        try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: sendHello
        )
    }

    private func nextState(_ harness: BiometricUnlockTestHarness) async throws -> Bool {
        try await harness.awaitMessage { message in
            if case let .askReadiness(isOn) = message { isOn } else { nil }
        }
    }
}
