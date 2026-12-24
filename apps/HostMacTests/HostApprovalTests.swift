import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("The owner sends a test request from the Mac to the phone")
@MainActor
struct HostApprovalTests {
    @Test("A test request reaches the phone, and the Mac shows the answer [control:host-approval-test]")
    func requestOfTheOwnerReachesThePhone() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }

        let test = Task { await harness.controller.sendTestApproval() }
        let request = try await harness.nextApprovalRequest()
        #expect(request.subject == .test)
        #expect(request.secondsLeft == 120)
        #expect(harness.controller.approvalTest == .waiting(deviceName: "Owner iPhone"))
        try await harness.answer(request, .approved)

        #expect(try await harness.nextApprovalEnd() == .init(id: request.id, end: .done))
        await test.value
        #expect(harness.controller.approvalTest == .finished(.ended(.done)))
        #expect(harness.auditLog.readEntries().map(\.result) == ["started", "done"])
    }

    @Test("A locked Mac still accepts an answer that needs no screen [control:host-approval-locked]")
    func lockedMacAcceptsAnAnswer() async throws {
        let harness = try await startMac(isLocked: true)
        defer { Task { await harness.stop() } }

        let test = Task { await harness.controller.sendTestApproval() }
        try await harness.answer(harness.nextApprovalRequest(), .approved)
        await test.value

        #expect(harness.controller.approvalTest == .finished(.ended(.done)))
        #expect(harness.injector.count() == 0)
    }

    @Test("View-Only that starts ends the open request, and the phone learns it [control:host-approval-view-only]")
    func viewOnlyEndsTheOpenRequest() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }

        let test = Task { await harness.controller.sendTestApproval() }
        let request = try await harness.nextApprovalRequest()
        await harness.controller.setViewOnly(true)

        #expect(try await harness.nextApprovalEnd() == .init(id: request.id, end: .withdrawn))
        await test.value
        await harness.controller.sendTestApproval()
        #expect(harness.controller.approvalTest == .finished(.notAsked(.viewOnly)))
    }

    @Test("With no phone, or with an older one, the Mac asks nobody [control:host-approval-not-asked]")
    func macWithNoPhoneAsksNobody() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        await controller.sendTestApproval()
        #expect(controller.approvalTest == .finished(.notAsked(.noDevice)))

        let harness = try await startMac(features: .v1Baseline.subtracting(.approvals))
        defer { Task { await harness.stop() } }
        await harness.controller.sendTestApproval()
        #expect(harness.controller.approvalTest == .finished(.notAsked(.olderDevice)))
    }

    @Test("Removing the phone ends its request in its first step [control:host-approval-removed]")
    func removingThePhoneEndsItsRequest() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        let test = Task { await harness.controller.sendTestApproval() }
        _ = try await harness.nextApprovalRequest()
        let peer = try #require(harness.controller.pairedPeers.first)

        let removal = Task.immediate { try await harness.controller.revokePeer(peer) }
        #expect(harness.controller.approvalDesk.isWithdrawn)
        #expect(harness.controller.activeSessionID != nil)
        try await removal.value
        await test.value

        #expect(harness.controller.approvalTest == .finished(.ended(.withdrawn)))
    }

    @Test("A stop of the sharing ends the request, also when the picture comes back [control:host-approval-stopped]")
    func stopOfTheSharingEndsTheRequest() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.surfaceState.activeDisplayStreamID != nil }
        let test = Task { await harness.controller.sendTestApproval() }
        let request = try await harness.nextApprovalRequest()

        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)

        #expect(try await harness.nextApprovalEnd() == .init(id: request.id, end: .withdrawn))
        await test.value
        let shown = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }
        #expect(shown.rejection == nil)
        try await harness.answer(request, .approved)
        #expect(try await harness.nextApprovalEnd() == .init(id: request.id, end: .expired))
        #expect(harness.auditLog.readEntries().map(\.result) == ["withdrawn"])
    }

    @Test("A phone that disconnects ends its request [control:host-approval-disconnect]")
    func phoneThatDisconnectsEndsItsRequest() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        let test = Task { await harness.controller.sendTestApproval() }
        _ = try await harness.nextApprovalRequest()

        await harness.client.close()
        await test.value

        #expect(harness.controller.approvalTest == .finished(.ended(.withdrawn)))
    }

    @Test(
        "Settings gives each outcome its own sentence [control:host-approval-sentences]",
        arguments: [
            (.ended(.done), "Approved. Your phone can answer this Mac."),
            (.ended(.denied), "Denied on the phone. This Mac did nothing."),
            (.ended(.expired), "Nobody answered in time. This Mac did nothing."),
            (.ended(.changed), "The request changed before the answer. This Mac did nothing."),
            (.ended(.failed), "This Mac could not finish the request. It did nothing."),
            (.ended(.withdrawn), "The connection or the control of this Mac ended. This Mac did nothing."),
            (.notAsked(.noDevice), "No iPhone or iPad controls this Mac now. Open Vetro there and connect first."),
            (.notAsked(.olderDevice), "Update Vetro on your iPhone or iPad first."),
            (.notAsked(.viewOnly), "View-Only is on, or somebody stopped sharing. No device can approve now."),
            (.notAsked(.refused(.busy)), "Another request waits for its answer."),
            (.notAsked(.refused(.tooMany)), "Too many requests. Wait a minute.")
        ] as [(ApprovalOutcome, String)]
    )
    func settingsNamesEachOutcome(outcome: ApprovalOutcome, sentence: String) {
        #expect(HostApprovalTest.finished(outcome).line == sentence)
    }

    private func startMac(
        isLocked: Bool = false,
        features: ProtocolFeatureSet = .v1Baseline
    ) async throws -> BiometricUnlockTestHarness {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: isLocked,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        try await harness.send(.hello(
            HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: features)
        ))
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }
        return harness
    }
}

private struct ApprovalEnding: Equatable {
    let id: UUID
    let end: ApprovalEnd
}

private extension BiometricUnlockTestHarness {
    func nextApprovalRequest() async throws -> ApprovalRequest {
        try await awaitMessage { message in
            if case let .approvalRequest(request) = message { request } else { nil }
        }
    }

    func nextApprovalEnd() async throws -> ApprovalEnding {
        try await awaitMessage { message in
            if case let .approvalEnded(id, end) = message { ApprovalEnding(id: id, end: end) } else { nil }
        }
    }

    func answer(_ request: ApprovalRequest, _ decision: ApprovalDecision) async throws {
        try await send(.approvalAnswer(
            ApprovalAnswer(id: request.id, nonce: request.nonce, decision: decision)
        ))
    }
}
