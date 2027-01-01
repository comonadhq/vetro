import CoreProtocol
import Foundation
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("An unlock in the wait after a Session", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostUnlockInTheWaitTests {
    @Test(
        "An unlock with no open Session ends the wait, also for a person who only reads [control:session-end-unlock]",
        arguments: [(SessionEndAction.lock, true), (.sleep, false)]
    )
    func unlockEndsTheWait(choice: SessionEndAction, isPhoneConnected: Bool) async throws {
        let mac = try await EndingMac.start(choice)
        try await mac.connect().close()
        try await mac.waitForTimer()
        let silent = isPhoneConnected ? try await mac.connect(saysHello: false) : nil

        for isLocked in [true, false] {
            mac.port.change { $0.isLocked = isLocked }
            await mac.controller.handleObservedScreenLockChange(isLocked)
        }

        #expect(mac.entries.map(\.result) == ["skipped_mac_in_use"])
        #expect(mac.entries.map(\.action) == [choice == .lock ? "session_end_lock" : "session_end_sleep"])
        #expect(mac.controller.power.unfinishedEnd == nil)
        await silent?.close()
        try await waitForMac { mac.controller.activeSessionID == nil && mac.clock.pendingDeadlines.isEmpty }
        #expect(mac.port.calls.isEmpty && mac.assertions.activeAssertions().isEmpty)
        await mac.stop()
    }

    @Test("An unlock from a phone keeps the wait when its Session ends first [control:session-end-phone-unlock]")
    func unlockFromALostPhoneKeepsTheWait() async throws {
        let password = "Correct-Horse-7"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: password
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitLockState()
        let controller = harness.controller
        try await controller.enableRemoteUnlock(password: password)
        _ = try await harness.awaitLockState()
        controller.setSessionEndAction(.lock)
        let challenge = try await harness.requestChallenge(requestID: UUID())
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)
        await arbiter.setControlWriteInterceptorForTesting { _, _ async throws(NetworkAdapterError) in
            _ = await controller.clearActiveSessionState()
            throw .connectionClosed
        }

        let isHandled = try await controller.handleBiometricUnlockControlMessage(
            .submitUnlockApproval(UnlockApprovalPayload(
                requestID: challenge.requestID,
                challengeID: challenge.challengeID,
                nonce: challenge.nonce,
                biometricOutcome: .authenticated
            )),
            sessionID: sessionID,
            on: arbiter
        )

        #expect(isHandled && !harness.powerPort.isScreenLocked())
        #expect(controller.activeSessionID == nil)
        for _ in 0 ..< 3 {
            harness.clockBox.advance(by: 60)
            await controller.handleObservedScreenLockChange(false)
            #expect(controller.power.unfinishedEnd?.sessionID == sessionID)
        }
        await controller.handleObservedScreenLockChange(true)
        await controller.handleObservedScreenLockChange(false)
        #expect(controller.power.unfinishedEnd?.sessionID == sessionID)

        for isLocked in [true, false] {
            harness.powerPort.setScreenLocked(isLocked)
            await controller.handleObservedScreenLockChange(isLocked)
        }
        #expect(controller.power.unfinishedEnd == nil)
        let entries = harness.auditLog.readEntries().filter { $0.action.hasPrefix("session_end") }
        #expect(entries.map(\.result) == ["skipped_mac_in_use"])
    }
}
