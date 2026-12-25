import CoreProtocol
import Foundation
import LocalAuthentication
import Synchronization
import Testing
@testable import VetroClient

private let pairAgainToApprove = "Pair this Mac again to approve here. "
    + "Vetro needs the Face ID or Touch ID of that pairing. You can deny."

private let noBiometricsNow = "Face ID or Touch ID does not work now. "
    + "Unlock this device with its passcode, or look in the Settings app."

extension ClientBiometricUnlockTests {
    @Test("Two taps on Approve ask for one check and send one answer [control:client-approval-once]")
    func twoTapsSendOneApproval() async throws {
        let phone = try await approvalPhone()
        let request = try await phone.receiveRequest()

        phone.store.approve(request.id)
        phone.store.approve(request.id)
        await phone.gate.resume(with: .authenticated)
        try await waitForCondition { await phone.answers().count == 1 }

        #expect(try await phone.answers() == [
            ApprovalAnswer(id: request.id, nonce: request.nonce, decision: .approved)
        ])
        #expect(phone.checks.started == 1)
        #expect(phone.store.approvalCard?.phase == .waitingForMac(.approved))
        try await phone.transport.enqueueControl(.approvalEnded(id: request.id, .done))
        try await waitForCondition { phone.store.approvalCard?.phase == .ended(.done) }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A check that does not match sends nothing, and the person can try again [control:client-approval-no-match]",
        arguments: [BiometricUnlockClientOutcome.cancelled, .failed, .unavailable]
    )
    func checkThatDoesNotMatchSendsNothing(outcome: BiometricUnlockClientOutcome) async throws {
        let phone = try await approvalPhone()
        let request = try await phone.receiveRequest()

        phone.store.approve(request.id)
        await phone.gate.resume(with: outcome)
        try await waitForCondition { phone.store.approvalCard?.phase == .asking }
        #expect(await phone.answers().isEmpty)
        phone.store.readApprovalBiometrics()
        #expect(phone.store.approvals.problem?.key == "Not approved yet. Try again, or tap Deny.")

        phone.store.approve(request.id)
        #expect(phone.store.isApprovalPromptOpen)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("The check takes no passcode and no earlier match [control:client-approval-policy]")
    func checkTakesNoPasscode() {
        let check = FreshBiometricCheck()
        #expect(check.policy == .deviceOwnerAuthenticationWithBiometrics)
        #expect(check.makeContext().touchIDAuthenticationAllowableReuseDuration == 0)
        #expect(check.makeContext().localizedFallbackTitle?.isEmpty == true)
    }

    @Test("Deny needs no check and stops an open one [control:client-approval-deny]")
    func denyNeedsNoCheck() async throws {
        let phone = try await approvalPhone()
        let first = try await phone.receiveRequest()
        await phone.store.deny(first.id)
        #expect(phone.checks.started == 0)
        try await phone.transport.enqueueControl(.approvalEnded(id: first.id, .denied))
        try await waitForCondition { phone.store.approvalCard?.phase == .ended(.denied) }
        phone.store.closeApproval(first.id)

        let second = try await phone.receiveRequest()
        phone.store.approve(second.id)
        await phone.store.deny(second.id)
        try await waitForCondition { phone.checks.stopped == 1 }
        await phone.gate.resume(with: .authenticated)

        #expect(await phone.answers().map(\.decision) == [.denied, .denied])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A request that ends during the check gets no approval [control:client-approval-ends-check]")
    func requestThatEndsDuringTheCheckGetsNoApproval() async throws {
        let phone = try await approvalPhone()
        let request = try await phone.receiveRequest()
        phone.store.approve(request.id)

        try await phone.transport.enqueueControl(.approvalEnded(id: request.id, .withdrawn))
        try await waitForCondition { phone.store.approvalCard?.phase == .ended(.withdrawn) }
        try await waitForCondition { phone.checks.stopped == 1 }
        await phone.gate.resume(with: .authenticated)
        await phone.store.sendControlMessage(.ping(timestampMs: 1))

        #expect(await phone.answers().isEmpty)
        #expect(phone.store.approvalCard?.phase == .ended(.withdrawn))
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("The background stops the check of a phone with no App Lock [control:client-approval-background]")
    func backgroundStopsTheCheck() async throws {
        let phone = try await approvalPhone()
        let request = try await phone.receiveRequest()
        phone.store.approve(request.id)

        await phone.store.handleScenePhaseChange(.background)
        try await waitForCondition { phone.checks.stopped == 1 }
        await phone.gate.resume(with: .authenticated)
        await phone.store.sendControlMessage(.ping(timestampMs: 1))

        #expect(await phone.answers().isEmpty)
        #expect(phone.store.approvalCard?.phase == .asking)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("On a locked Mac, a waiting request leaves Unlock in reach [control:client-approval-unlock]")
    func requestLeavesUnlockInReach() async throws {
        let phone = try await approvalPhone()
        try await phone.transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { phone.store.canOfferBiometricMacUnlock }
        try phone.store.applyApprovalControl(.approvalRequest(.sample()))

        let text = try await recognizeRenderedLines(
            in: WorkspaceStatusBannersOverlay(store: phone.store, showsApproval: true),
            size: CGSize(width: 402, height: 300),
            style: .light
        ).map(\.text)

        let review = try #require(text.firstIndex { $0.contains("Review") }, "\(text)")
        let unlock = try #require(text.firstIndex { $0.contains("Unlock") }, "\(text)")
        #expect(review < unlock, "\(text)")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Only one Face ID prompt runs, for an unlock or for an approval [control:client-approval-one-prompt]")
    func approvalWaitsForTheUnlock() async throws {
        let phone = try await approvalPhone()
        try await phone.transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { phone.store.canOfferBiometricMacUnlock }
        #expect(await phone.store.requestBiometricMacUnlock() != nil)
        let request = try await phone.receiveRequest()

        phone.store.approve(request.id)

        #expect(phone.checks.started == 0)
        #expect(phone.store.approvalCard?.phase == .asking)
        await phone.store.disconnect(reason: "test complete")

        let other = try await approvalPhone()
        try await other.transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { other.store.canOfferBiometricMacUnlock }
        try await other.store.approve(other.receiveRequest().id)
        #expect(other.store.isApprovalPromptOpen)
        #expect(await other.store.requestBiometricMacUnlock() == nil)
        #expect(await !other.transport.sentControlMessages.contains { message in
            if case .requestUnlockChallenge = message { true } else { false }
        })
        await other.store.disconnect(reason: "test complete")
    }

    @Test("A lock of the Mac does not cover the request during Face ID [control:client-approval-lock-message]")
    func lockOfTheMacDoesNotCoverTheRequest() async throws {
        let phone = try await approvalPhone()
        let request = try await phone.receiveRequest()
        phone.store.approve(request.id)
        await phone.store.handleScenePhaseChange(.inactive)

        phone.store.handleIncomingHostLockState(
            HostLockStatePayload(isScreenLocked: true, isRemoteUnlockEnabled: false, isRemoteUnlockConfigured: false),
            token: phone.store.activeSessionToken
        )

        #expect(!phone.store.privacyCoverCoordinator.hasInstalledCover)
        await phone.store.handleScenePhaseChange(.active)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("App Lock hides a request and stops its check [control:client-approval-app-lock]")
    func appLockHidesARequest() async throws {
        let lock = FaceIDLockController(
            authPort: CountingPrivacyAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lock.enableLock())
        let phone = try await approvalPhone(lock: lock)
        let request = try await phone.receiveRequest()
        phone.store.approve(request.id)
        #expect(phone.store.isApprovalPromptOpen)

        await phone.store.handleScenePhaseChange(.background)
        #expect(phone.store.approvalCard == nil)
        try await waitForCondition { phone.checks.stopped == 1 }
        await phone.gate.resume(with: .authenticated)
        await phone.store.sendControlMessage(.ping(timestampMs: 1))

        #expect(await phone.answers().isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Face ID of the approval does not lock Vetro or hide the request [control:client-approval-prompt-visible]")
    func approvalPromptKeepsTheRequestVisible() async throws {
        let lock = FaceIDLockController(
            authPort: CountingPrivacyAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lock.enableLock())
        let phone = try await approvalPhone(lock: lock)
        let request = try await phone.receiveRequest()

        phone.store.approve(request.id)
        await phone.store.handleScenePhaseChange(.inactive)

        #expect(!lock.isLocked)
        #expect(!phone.store.privacyCoverCoordinator.hasInstalledCover)
        #expect(phone.store.approvalCard?.id == request.id)
        await phone.store.handleScenePhaseChange(.active)
        await phone.gate.resume(with: .authenticated)
        try await waitForCondition { await phone.answers().map(\.decision) == [.approved] }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "Other biometrics than at the Pairing approve nothing, and Deny still works [control:client-approval-pairing]",
        arguments: [
            OtherBiometrics(paired: nil, current: pairedBiometrics, notice: pairAgainToApprove),
            OtherBiometrics(paired: Data("one more face".utf8), current: pairedBiometrics, notice: pairAgainToApprove),
            OtherBiometrics(paired: pairedBiometrics, current: nil, notice: noBiometricsNow),
            OtherBiometrics(paired: nil, current: nil, notice: noBiometricsNow)
        ]
    )
    func otherBiometricsApproveNothing(biometrics: OtherBiometrics) async throws {
        let phone = try await approvalPhone(paired: biometrics.paired, current: biometrics.current)
        let request = try await phone.receiveRequest()

        phone.store.approve(request.id)

        #expect(phone.store.approvals.problem?.key == biometrics.notice)
        #expect(!phone.store.approvals.canApprove)
        #expect(phone.checks.started == 0)
        await phone.store.deny(request.id)
        #expect(await phone.answers().map(\.decision) == [.denied])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A request with no answer ends on the phone by itself [control:client-approval-time]")
    func requestWithNoAnswerEnds() async throws {
        let phone = try await approvalPhone()
        let request = try ApprovalRequest.sample(seconds: 3)
        phone.store.applyApprovalControl(.approvalRequest(request))
        phone.store.openApproval(request.id)

        try await waitForCondition(attempts: 1000) { phone.store.approvalCard?.phase == .ended(.expired) }

        await phone.store.disconnect(reason: "test complete")
    }

    @Test("An iPad approves with the biometrics of its Pairing [control:client-approval-ipad]")
    func iPadApproves() async throws {
        let phone = try await approvalPhone(isPhone: false)
        let request = try await phone.receiveRequest()

        phone.store.approve(request.id)
        await phone.gate.resume(with: .authenticated)

        try await waitForCondition { await phone.answers().map(\.decision) == [.approved] }
        #expect(!phone.store.canOfferBiometricMacUnlock)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A Session that ends after the approval gives an unknown result [control:client-approval-unknown]")
    func lostSessionGivesAnUnknownResult() async throws {
        let phone = try await approvalPhone()
        let request = try await phone.receiveRequest()
        phone.store.approve(request.id)
        await phone.gate.resume(with: .authenticated)
        try await waitForCondition { await phone.answers().count == 1 }

        await phone.store.disconnect(reason: "test complete")

        #expect(phone.store.approvalCard?.phase == .unknownResult)
        phone.store.closeApproval(request.id)
        #expect(phone.store.approvalCard == nil)
    }

    @Test("Before Review and in the first moment after it, no tap is an answer [control:client-approval-review]")
    func noAnswerBeforeReview() async throws {
        let phone = try await approvalPhone()
        let request = try ApprovalRequest.sample()
        phone.store.applyApprovalControl(.approvalRequest(request))

        phone.store.approve(request.id)
        await phone.store.deny(request.id)
        phone.store.openApproval(request.id)
        #expect(phone.store.approvals.answersFrom != nil)
        phone.store.approve(request.id)
        await phone.store.deny(request.id)

        #expect(phone.checks.started == 0)
        #expect(await phone.answers().isEmpty)
        #expect(phone.store.approvalCard?.phase == .asking)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A second request never changes the open panel, and it shows after Done [control:client-approval-next]")
    func secondRequestWaitsBehindThePanel() async throws {
        let phone = try await approvalPhone()
        let first = try await phone.receiveRequest()
        let second = try ApprovalRequest.sample()
        phone.store.applyApprovalControl(.approvalEnded(id: first.id, .expired))
        phone.store.applyApprovalControl(.approvalRequest(second))

        #expect(phone.store.approvalCard?.id == first.id)
        #expect(phone.store.isApprovalPanelOpen)
        phone.store.closeApproval(first.id)

        #expect(phone.store.approvalCard?.id == second.id)
        #expect(!phone.store.isApprovalPanelOpen)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A tap in the first moment of a result does not close it [control:client-approval-rest]")
    func firstTapDoesNotCloseAResult() async throws {
        for isDone in [true, false] {
            let phone = try await approvalPhone()
            func tap(_ id: UUID) {
                if isDone {
                    phone.store.finishApproval(id)
                } else {
                    phone.store.leaveApproval(id)
                }
            }
            let request = try await phone.receiveRequest()
            phone.store.applyApprovalControl(.approvalEnded(id: request.id, .expired))

            tap(request.id)
            #expect(phone.store.approvalCard?.phase == .ended(.expired))
            #expect(phone.store.isApprovalPanelOpen)

            phone.store.approvals.resultRest = TapRest()
            tap(request.id)
            #expect(phone.store.approvalCard == nil)
            await phone.store.disconnect(reason: "test complete")
        }
        var rest = TapRest()
        let start = ContinuousClock.now
        rest.start(at: start)
        #expect(!rest.isOver(at: start + .milliseconds(699)))
        #expect(rest.isOver(at: start + .milliseconds(700)))
    }

    @Test("In the strip, a new request takes the place of an old result [control:client-approval-strip-result]")
    func newRequestReplacesAnOldResultInTheStrip() async throws {
        let phone = try await approvalPhone()
        let first = try ApprovalRequest.sample()
        let second = try ApprovalRequest.sample()
        phone.store.applyApprovalControl(.approvalRequest(first))
        phone.store.applyApprovalControl(.approvalEnded(id: first.id, .expired))
        #expect(phone.store.approvalCard?.phase == .ended(.expired))

        phone.store.applyApprovalControl(.approvalRequest(second))

        #expect(phone.store.approvalCard?.id == second.id)
        phone.store.applyApprovalControl(.approvalEnded(id: second.id, .withdrawn))
        #expect(phone.store.approvalCard == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A request that a person opened never goes away with no message [control:client-approval-opened]",
        arguments: LeftRequest.allCases
    )
    func openedRequestKeepsItsEnd(left: LeftRequest) async throws {
        let phone = try await approvalPhone()
        let request = try await phone.receiveRequest()
        if left == .approved {
            phone.store.approve(request.id)
            await phone.gate.resume(with: .authenticated)
            try await waitForCondition { phone.store.approvalCard?.phase == .waitingForMac(.approved) }
        }
        if left == .lostSession {
            phone.store.endApprovalsOfSession()
            phone.store.endApprovalsOfSession()
        } else {
            phone.store.leaveApproval(request.id)
            phone.store.applyApprovalControl(.approvalEnded(id: request.id, .withdrawn))
        }

        #expect(phone.store.approvalCard?.id == request.id)
        #expect(phone.store.approvalCard?.phase == .ended(.withdrawn))
        #expect(!phone.store.isApprovalPanelOpen)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A request leaves an open page alone, and only Review closes it [control:client-approval-pages]")
    func onlyReviewClosesAPage() async throws {
        let phone = try await approvalPhone()
        let request = try ApprovalRequest.sample()
        phone.store.openPage = .settings
        let epoch = phone.store.surfaceLaunchSheetDismissal.epoch

        phone.store.applyApprovalControl(.approvalRequest(request))
        #expect(phone.store.openPage == .settings)
        #expect(phone.store.surfaceLaunchSheetDismissal.epoch == epoch)

        phone.store.openApproval(request.id, closingPages: true)
        #expect(phone.store.surfaceLaunchSheetDismissal.epoch == epoch + 1)
        #expect(phone.store.isApprovalPanelOpen)
        await phone.store.disconnect(reason: "test complete")
    }

    private func approvalPhone(
        lock: FaceIDLockController? = nil,
        paired: Data? = pairedBiometrics,
        current: Data? = pairedBiometrics,
        isPhone: Bool = true
    ) async throws -> ApprovalPhone {
        let gate = BiometricContinuationGate()
        let checks = CheckCounter()
        let (store, transport) = try await makeConnectedStore(
            lockController: lock,
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { isPhone },
                evaluateBiometrics: { _ in
                    checks.start()
                    return await withTaskCancellationHandler {
                        await gate.wait()
                    } onCancel: {
                        checks.stop()
                    }
                },
                readBiometricState: { current }
            ),
            biometricState: paired
        )
        return ApprovalPhone(store: store, transport: transport, gate: gate, checks: checks)
    }
}

enum LeftRequest: CaseIterable {
    case read
    case approved
    case lostSession
}

private final class CheckCounter: Sendable {
    private let state = Mutex((started: 0, stopped: 0))

    var started: Int {
        state.withLock { $0.started }
    }

    var stopped: Int {
        state.withLock { $0.stopped }
    }

    func start() {
        state.withLock { $0.started += 1 }
    }

    func stop() {
        state.withLock { $0.stopped += 1 }
    }
}

@MainActor
private struct ApprovalPhone {
    let store: WorkspaceStore
    let transport: ScriptedHostUpdateTransport
    let gate: BiometricContinuationGate
    let checks: CheckCounter

    func receiveRequest() async throws -> ApprovalRequest {
        let request = try ApprovalRequest.sample()
        try await transport.enqueueControl(.approvalRequest(request))
        for _ in 0 ..< 100 where store.approvals.inbox.shown?.id != request.id {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.approvalCard?.id == request.id)
        store.openApproval(request.id)
        store.approvalPanelAppeared(at: .now - .seconds(1))
        return request
    }

    func answers() async -> [ApprovalAnswer] {
        await transport.sentControlMessages.compactMap {
            if case let .approvalAnswer(answer) = $0 { answer } else { nil }
        }
    }
}
