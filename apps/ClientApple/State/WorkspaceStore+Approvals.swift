import CoreProtocol
import Foundation
import SwiftUI
import UIKit

struct ClientApprovals {
    struct Finish {
        let id: UUID
        let sent: ApprovalDecision?
        let at: Date?
    }

    static let settlingTime = TapRest.time
    static let lastSeconds = Duration.seconds(10)

    var inbox = ApprovalInbox()
    var macName = ""
    var openID: UUID?
    var lastOpenedID: UUID?
    var answersFrom: ContinuousClock.Instant?
    var stripAnswersFrom: ContinuousClock.Instant?
    var resultRest = TapRest()
    var problem: LocalizedStringResource?
    var canApprove = true
    var isAlmostOver = false
    var arrivals = 0
    var finish: Finish?
    var impact: @MainActor () -> Void = { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
    var checkTask: Task<Void, Never>?
    var promptToken: UUID?
    var timeTask: Task<Void, Never>?
}

enum PairingBiometrics {
    case same
    case needsTokenVerification
    case changed
    case unavailable
    case neverSaved

    var approvalRefusal: LocalizedStringResource? {
        switch self {
        case .same, .needsTokenVerification:
            nil
        case .changed:
            "Pair this Mac again to approve here. Vetro needs the Face ID or Touch ID of that pairing. You can deny."
        case .unavailable, .neverSaved:
            "Face ID or Touch ID does not work now. Unlock this device with its passcode, or look in the Settings app."
        }
    }
}

extension WorkspaceStore {
    var pairingBiometrics: PairingBiometrics {
        guard let record = activeConnectedHostRecord else {
            return .neverSaved
        }
        switch record.biometricBinding {
        case let .currentSetToken(savedHash):
            guard let current = macUnlockAuthenticator.biometricState() else {
                return .unavailable
            }
            guard macUnlockAuthenticator.hasValidBiometricToken(forHostPublicKeyHex: record.publicKeyHex) else {
                return .changed
            }
            return savedHash == current ? .same : .needsTokenVerification
        case let .legacyStateHash(paired):
            guard let current = macUnlockAuthenticator.biometricState() else {
                return .unavailable
            }
            return paired == current ? .same : .changed
        case .none:
            return macUnlockAuthenticator.isBiometryAvailable ? .changed : .neverSaved
        }
    }

    var approvalCard: ApprovalCard? {
        faceIDLockController.shouldBlockVideoFrames ? nil : approvals.inbox.shown
    }

    var isApprovalPanelOpen: Bool {
        approvals.openID != nil && approvalCard?.id == approvals.openID
    }

    var isApprovalPromptOpen: Bool {
        approvals.inbox.shown?.phase == .checkingPerson
    }

    func applyApprovalControl(_ message: ControlMessage) {
        history.recordApproval(message)
        switch message {
        case let .approvalRequest(request):
            if let earlier = approvals.inbox.shown, earlier.phase.isOver, approvals.openID != earlier.id {
                closeApproval(earlier.id)
            }
            let previousID = approvals.inbox.shown?.id
            changeInbox { $0.receive(request, at: .now) }
            if approvals.inbox.shown?.id != previousID {
                approvals.problem = nil
                approvals.canApprove = true
            }
            approvals.macName = macDisplayName
            approvals.arrivals += 1
            if voiceRemote.isActive { voiceRemote.pauseForApproval() }
            followApprovalTime()
            openAskedStep(request)
            performPendingAlertActionIfReady()
        case let .approvalEnded(id, end):
            if ask.approvedID == id, ask.isRunning {
                ask.didFinishApproval = end == .done
                ask.approvedID = nil
            }
            if approvals.inbox.shown?.id == id {
                stopApprovalCheck()
            }
            changeInbox { $0.receiveEnd(of: id, end) }
            forgetUnreadWithdrawal()
        default:
            break
        }
    }

    func openApproval(_ id: UUID, closingPages: Bool = false) {
        guard approvalCard?.id == id, approvalCard?.phase == .asking else {
            return
        }
        showApprovalPanel(for: id)
        approvals.lastOpenedID = id
        approvals.problem = nil
        approvals.canApprove = true
        approvalPanelAppeared()
        readApprovalBiometrics()
        if closingPages {
            triggerSurfaceLaunchSheetDismissal(keepsPlanPage: false, keepsPhotos: true)
        }
    }

    func approvalPanelAppeared(at now: ContinuousClock.Instant = .now) {
        approvals.answersFrom = now + ClientApprovals.settlingTime
    }

    func approvalStripAppeared(at now: ContinuousClock.Instant = .now) {
        approvals.stripAnswersFrom = now + ClientApprovals.settlingTime
    }

    func approvalEndWasSeen(_ id: UUID) {
        if isApprovalPanelOpen {
            approvals.inbox.noteEndWasSeen(of: id)
        }
    }

    func readApprovalBiometrics() {
        guard isApprovalPanelOpen, approvalCard?.phase == .asking else {
            return
        }
        let refusal: LocalizedStringResource? = if case let .refused(state) = biometricDecisionForMacAction {
            state.approvalRefusal
        } else {
            nil
        }
        if refusal != nil || !approvals.canApprove {
            approvals.problem = refusal
        }
        approvals.canApprove = refusal == nil
    }

    func approve(_ id: UUID) {
        guard takesApprovalAnswer(for: id), isSceneActive, !macUnlockState.isInProgress, !isCheckingWindowButton else {
            return
        }
        readApprovalBiometrics()
        guard approvals.canApprove, let request = approvals.inbox.startCheck(of: id, at: .now) else {
            return
        }
        startApprovalExecution(for: request)
    }

    func approveInline(_ id: UUID) {
        guard takesInlineApprovalAnswer(for: id),
              isSceneActive,
              !macUnlockState.isInProgress,
              !passwordFillState.isInProgress,
              !isCheckingWindowButton
        else {
            return
        }
        if case .refused = biometricDecisionForMacAction {
            openApproval(id)
            return
        }
        approvals.problem = nil
        approvals.canApprove = true
        approvals.inbox.noteEndWasSeen(of: id)
        guard let request = approvals.inbox.startCheck(of: id, at: .now) else {
            return
        }
        startApprovalExecution(for: request)
    }

    func denyInline(_ id: UUID) async {
        guard takesInlineApprovalAnswer(for: id) else {
            return
        }
        stopApprovalCheck()
        await sendApprovalAnswer(to: id, .denied)
    }

    private func startApprovalExecution(for request: ApprovalRequest) {
        let id = request.id
        switch biometricDecisionForMacAction {
        case let .refused(state):
            approvals.inbox.returnToAsking(id)
            approvals.problem = state.approvalRefusal
            approvals.canApprove = false
            return
        case .proceedWithoutPrompt:
            sendTrustedApprovalAnswer(id)
            return
        case .requireFreshPrompt:
            if isAskCheckFresh(for: request), pairingBiometrics == .same {
                sendTrustedApprovalAnswer(id)
                return
            }
        }
        let lockGeneration = faceIDLockController.lockGeneration
        let hostPublicKeyHex = activeConnectedHostPublicKeyHex
        let binding = activePairingBiometricBinding
        approvals.promptToken = faceIDLockController.beginExternalBiometricPrompt()
        let reason = String(localized: "Approve the request from \(approvals.macName)")
        approvals.checkTask = Task { @MainActor [weak self] in
            guard let outcome = await self?.macUnlockAuthenticator.checkPerson(
                      forHostPublicKeyHex: hostPublicKeyHex,
                      binding: binding,
                      reason: reason
                  ),
                  let self, !Task.isCancelled
            else {
                return
            }
            if outcome == .authenticated {
                await self.refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex: hostPublicKeyHex)
            }
            let isOwner = outcome == .authenticated
                && self.pairingBiometrics == .same
                && self.faceIDLockController.lockGeneration == lockGeneration
            let wasChecking = self.isApprovalPromptOpen
            if !isOwner {
                self.approvals.inbox.returnToAsking(id)
            }
            if wasChecking {
                self.finishApprovalPrompt(ownerApproved: isOwner)
            }
            guard isOwner else {
                self.explainFailedCheck()
                return
            }
            await self.sendApprovalAnswer(to: id, .approved)
        }
    }

    private func sendTrustedApprovalAnswer(_ id: UUID) {
        approvals.checkTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            guard self.pairingBiometrics == .same else {
                self.approvals.inbox.returnToAsking(id)
                self.explainFailedCheck()
                return
            }
            await self.sendApprovalAnswer(to: id, .approved)
        }
    }

    func deny(_ id: UUID) async {
        guard takesApprovalAnswer(for: id) else {
            return
        }
        stopApprovalCheck()
        await sendApprovalAnswer(to: id, .denied)
    }

    func denyFromAlert(_ id: UUID) async {
        guard approvalCard?.id == id, approvalCard?.phase == .asking else {
            return
        }
        stopApprovalCheck()
        await sendApprovalAnswer(to: id, .denied)
    }

    func leaveApproval(_ id: UUID) {
        guard approvalCard?.id == id else {
            return
        }
        guard approvalCard?.phase.isOver != true else {
            finishApproval(id)
            return
        }
        stopApprovalCheck()
        showApprovalPanel(for: nil)
    }

    func finishApproval(_ id: UUID) {
        if approvals.resultRest.isOver() {
            closeApproval(id)
        }
    }

    func closeApproval(_ id: UUID) {
        let closed = approvals.inbox.shown
        changeInbox { $0.close(id, at: .now) }
        guard approvals.inbox.shown?.id != id else {
            return
        }
        if closed?.phase == .unknownResult, closed?.request.subject.isAskStep == true, ask.state == .ended(.lost) {
            closeAsk()
        }
        showApprovalPanel(for: nil)
        followApprovalTime()
        if ask.state == .ended(.otherRequestOpen) {
            closeAsk()
        }
    }

    func stopApprovalCheck() {
        approvals.checkTask?.cancel()
        approvals.checkTask = nil
        let wasChecking = isApprovalPromptOpen
        if let id = approvals.inbox.shown?.id {
            approvals.inbox.returnToAsking(id)
        }
        if wasChecking {
            finishApprovalPrompt(ownerApproved: false)
        }
    }

    func endAnswersOfSession(isNews: Bool) {
        endApprovalsOfSession()
        endJobOfSession(isNews: isNews)
        endAskOfSession()
    }

    func endApprovalsOfSession() {
        stopApprovalCheck()
        approvals.timeTask?.cancel()
        changeInbox { $0.endSession() }
        forgetUnreadWithdrawal()
        showApprovalPanel(for: nil)
    }

    private func changeInbox(_ change: (inout ApprovalInbox) -> Void) {
        let question = sessionQuestion
        let earlier = approvals.inbox.shown
        change(&approvals.inbox)
        updateSessionNotice(after: question)
        let now = approvals.inbox.shown
        if earlier?.id != now?.id {
            approvals.finish = nil
            approvals.stripAnswersFrom = now?.phase == .asking ? .now + ClientApprovals.settlingTime : nil
        }
        if let earlier, let now, earlier.id == now.id, !earlier.phase.isOver, now.phase.isOver {
            approvals.resultRest.start()
            let sent: ApprovalDecision? = if case let .waitingForMac(answer) = earlier.phase { answer } else { nil }
            let visible = isSceneActive && !faceIDLockController.shouldBlockVideoFrames
            approvals.finish = ClientApprovals.Finish(id: now.id, sent: sent, at: visible ? .now : nil)
            if visible, now.phase == .ended(.done), sent == .approved {
                approvals.impact()
            }
        }
        if earlier?.id != now?.id || earlier?.phase.isOver != now?.phase.isOver {
            restOpenPanel()
        }
    }

    private func restOpenPanel() {
        if isJobPanelOpen {
            jobPanelAppeared()
        }
        if isAskPanelOpen {
            ask.rest.start()
        }
    }

    private func showApprovalPanel(for id: UUID?) {
        guard approvals.openID != id else {
            return
        }
        if id != nil {
            finishPhoneText()
        }
        approvals.openID = id
        jobs.isPanelOpen = jobs.isPanelOpen && id == nil
        enqueueReconcileWorkspaceFocus(pauseReason: .modalPresented)
    }

    private func takesApprovalAnswer(for id: UUID) -> Bool {
        guard isApprovalPanelOpen, approvals.openID == id, let start = approvals.answersFrom else {
            return false
        }
        return start <= .now
    }

    private func takesInlineApprovalAnswer(for id: UUID) -> Bool {
        guard approvalCard?.id == id,
              approvalCard?.request.subject.isMacPrompt == true,
              approvalCard?.phase == .asking,
              let start = approvals.stripAnswersFrom
        else {
            return false
        }
        return start <= .now
    }

    private func explainFailedCheck() {
        if case let .refused(state) = biometricDecisionForMacAction {
            approvals.problem = state.approvalRefusal
            approvals.canApprove = false
            return
        }
        readApprovalBiometrics()
        if approvals.canApprove {
            approvals.problem = "Not approved yet. Try again, or tap Deny."
        }
    }

    private func forgetUnreadWithdrawal() {
        if let card = approvals.inbox.shown, card.phase == .ended(.withdrawn), approvals.lastOpenedID != card.id {
            closeApproval(card.id)
        }
    }

    private func finishApprovalPrompt(ownerApproved: Bool) {
        let token = approvals.promptToken
        approvals.promptToken = nil
        endBiometricPrompt(token, ownerApproved: ownerApproved)
    }

    private func sendApprovalAnswer(to id: UUID, _ decision: ApprovalDecision) async {
        guard let answer = approvals.inbox.prepareAnswer(to: id, decision, at: .now) else {
            return
        }
        if decision == .approved, approvals.inbox.shown?.request.subject.isAskStep == true {
            ask.isStepApproved = true
            ask.approvedID = id
        }
        await sendControlMessage(.approvalAnswer(answer), while: { [weak self] in
            self?.approvals.inbox.startSending(id, at: .now) == true
        })
    }

    private func followApprovalTime() {
        approvals.timeTask?.cancel()
        approvals.isAlmostOver = false
        guard let end = approvals.inbox.shown?.endsAt else {
            return
        }
        approvals.timeTask = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            let lastSeconds = end - ClientApprovals.lastSeconds
            if lastSeconds > .now {
                guard await (try? clock.sleep(until: lastSeconds)) != nil else {
                    return
                }
                self?.approvals.isAlmostOver = true
            }
            guard await (try? clock.sleep(until: end)) != nil, let self else {
                return
            }
            self.stopApprovalCheck()
            self.changeInbox { $0.passTime(to: .now) }
        }
    }
}
