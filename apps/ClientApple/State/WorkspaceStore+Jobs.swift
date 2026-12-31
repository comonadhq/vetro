import CoreProtocol
import Foundation
import SwiftUI

struct ClientJobs {
    var confirmation = WindowButtonConfirmation()
    var board = JobBoard()
    var macName = ""
    var isPanelOpen = false
    var hasChanged = false
    var answersFrom: ContinuousClock.Instant?
    var resultRest = TapRest()
    var answerLimit = Duration.seconds(5)
    var limitTask: Task<Void, Never>?
}

extension WorkspaceStore {
    var jobBoard: JobBoard? {
        jobs.board.state == nil || faceIDLockController.shouldBlockVideoFrames ? nil : jobs.board
    }

    var isJobPanelOpen: Bool {
        jobs.isPanelOpen && !needsActionOnMac && jobBoard?.dialog != nil
    }

    var isAnswerPanelOpen: Bool {
        isApprovalPanelOpen || isJobPanelOpen || isAskPanelOpen
    }

    func followFrontWindow() async {
        cancelWindowCheck()
        let id = UUID()
        jobs.board.follow(id)
        jobs.macName = macDisplayName
        limitJobAnswer { store in
            if store.jobs.board.state == nil, let end = try? JobState(
                id: id, app: "", title: "", phase: .ended(.notResponding)
            ) {
                store.changeJobBoard { $0.receive(end) }
                await store.sendControlMessage(.jobRequest(.stop(id: id)))
            }
        }
        await sendControlMessage(.jobRequest(.follow(id: id)))
    }

    func stopFollowing() async {
        let id = jobs.board.followedID
        closeJob()
        if let id {
            await sendControlMessage(.jobRequest(.stop(id: id)))
        }
    }

    func finishJob() {
        if jobs.resultRest.isOver() {
            closeJob()
        }
    }

    func closeJob() {
        cancelWindowCheck()
        jobs.limitTask?.cancel()
        changeJobBoard { $0.close() }
        showJobPanel(false)
    }

    func applyJobControl(_ message: ControlMessage) {
        switch message {
        case let .jobState(state):
            let earlier = jobs.board.dialog
            changeJobBoard { $0.receive(state) }
            if jobs.board.state == state { history.recordJob(state) }
            let dialog = jobs.board.dialog
            guard dialog != earlier else {
                return
            }
            cancelWindowCheck()
            jobs.hasChanged = isJobPanelOpen
            jobPanelAppeared()
            if dialog == nil {
                showJobPanel(false)
            }
        case let .jobSign(dialogID, number):
            jobs.board.receiveSign(number, for: dialogID)
        case let .jobAnswerResult(dialogID, result):
            finishJobAnswer(result, for: dialogID)
        case let .macPrompt(prompt):
            handleIncomingMacPrompt(prompt)
        case let .leaveField(message):
            handleIncomingLeaveField(message)
        default:
            applyAskControl(message)
        }
    }

    func openJobQuestion(closingPages: Bool = false) {
        guard !needsActionOnMac, jobBoard?.dialog != nil else {
            return
        }
        jobs.hasChanged = false
        showJobPanel(true)
        jobPanelAppeared()
        if closingPages {
            triggerSurfaceLaunchSheetDismissal(keepsPlanPage: false, keepsPhotos: true)
        }
    }

    func leaveJobQuestion() {
        cancelWindowCheck()
        showJobPanel(false)
    }

    func jobPanelAppeared(at now: ContinuousClock.Instant = .now) {
        jobs.answersFrom = now + ClientApprovals.settlingTime
    }

    func answerJob(_ action: JobAction, to dialogID: UUID) async {
        guard isJobPanelOpen, isSceneActive, !isCheckingWindowButton, !isApprovalPanelOpen,
              let start = jobs.answersFrom, start <= .now,
              let dialog = jobs.board.dialog, dialog.id == dialogID else { return }
        let context = askContext
        if case let .press(button) = action, jobs.confirmation.isOn {
            guard case let .buttons(buttons) = dialog.choices, buttons.indices.contains(Int(button)),
                  buttons[Int(button)].isEnabled, jobs.board.waitingFor == nil,
                  await confirmWindowButton(dialog, in: context) else { return }
        }
        guard isJobPanelOpen, jobs.board.dialog == dialog, askContext == context,
              !isApprovalPanelOpen, jobs.answersFrom == start else { return }
        let answer = jobs.board.startAnswer(action, to: dialogID, revision: readyInputSurfaceRevision)
        guard let answer else {
            if jobs.board.result == .notReady {
                showJobResult()
            }
            return
        }
        jobs.hasChanged = false
        limitJobAnswer { $0.jobs.board.noteNoReply(for: dialogID) }
        let sent = await sendControlMessage(.jobRequest(.answer(answer)), while: { [weak self] in
            guard let self else { return false }
            return self.askContext == context && self.jobs.board.dialog == dialog && self.isJobPanelOpen
                && self.jobs.board.waitingFor == dialogID && !self.needsActionOnMac
        })
        if !sent {
            finishJobAnswer(.notReady, for: dialogID)
        }
    }

    func endJobOfSession(isNews: Bool) {
        cancelWindowCheck()
        jobs.limitTask?.cancel()
        changeJobBoard { $0.loseSession(isNews: isNews) }
        showJobPanel(false)
    }

    private func changeJobBoard(_ change: (inout JobBoard) -> Void) {
        let question = sessionQuestion
        let wasOver = jobs.board.isOver
        change(&jobs.board)
        updateSessionNotice(after: question)
        if !wasOver, jobs.board.isOver {
            jobs.resultRest.start()
        }
    }

    private func finishJobAnswer(_ result: JobAnswerResult, for dialogID: UUID) {
        guard jobs.board.waitingFor == dialogID else {
            return
        }
        jobs.limitTask?.cancel()
        changeJobBoard { $0.receiveResult(result, for: dialogID) }
        if result == .done {
            showJobPanel(false)
        } else {
            showJobResult()
        }
    }

    private func showJobResult() {
        jobs.hasChanged = false
        jobPanelAppeared()
    }

    private func limitJobAnswer(_ end: @escaping @MainActor (WorkspaceStore) async -> Void) {
        jobs.limitTask?.cancel()
        jobs.limitTask = Task { @MainActor [weak self] in
            guard await (try? Task.sleep(for: self?.jobs.answerLimit ?? .zero)) != nil, let self else {
                return
            }
            await end(self)
        }
    }

    func pauseJobForMac() {
        cancelWindowCheck()
        if jobs.isPanelOpen {
            jobs.hasChanged = true
            jobPanelAppeared()
        }
    }

    private func showJobPanel(_ isOpen: Bool) {
        guard jobs.isPanelOpen != isOpen else {
            return
        }
        if isOpen {
            finishPhoneText()
        }
        jobs.isPanelOpen = isOpen
        enqueueReconcileWorkspaceFocus(pauseReason: .modalPresented)
    }
}

struct WindowButtonConfirmation {
    private static let key = "uk.co.comonad.vetro.client.confirmWindowButtons"
    private let preferences: any ClientPreferenceBackend
    private(set) var isOn: Bool
    var attempt: UUID?
    var task: Task<PairingBiometricCheckOutcome, Never>?
    var promptToken: UUID?
    var problem: LocalizedStringResource?

    init(preferences: any ClientPreferenceBackend = UserDefaultsClientPreferenceBackend()) {
        self.preferences = preferences
        isOn = preferences.bool(forKey: Self.key)
    }

    mutating func set(_ enabled: Bool) {
        if preferences.set(enabled, forKey: Self.key) { isOn = enabled }
    }
}

extension WorkspaceStore {
    var isCheckingWindowButton: Bool { jobs.confirmation.attempt != nil }

    func setWindowConfirmation(_ enabled: Bool) {
        cancelWindowCheck()
        jobs.confirmation.set(enabled)
    }

    func cancelWindowCheck() {
        jobs.confirmation.problem = nil
        guard isCheckingWindowButton else { return }
        jobs.confirmation.task?.cancel()
        finishWindowCheck(approved: false)
    }

    private func finishWindowCheck(approved: Bool) {
        let token = jobs.confirmation.promptToken
        jobs.confirmation.promptToken = nil
        jobs.confirmation.attempt = nil
        jobs.confirmation.task = nil
        endBiometricPrompt(token, ownerApproved: approved)
    }

    private func confirmWindowButton(_ dialog: JobDialog, in context: AskContext) async -> Bool {
        guard !isApprovalPromptOpen, ask.checkTask == nil, !macUnlockState.isInProgress,
              isEffectiveInputEnabled, inputBlockReason == nil else { return false }
        switch biometricDecisionForMacAction {
        case .proceedWithoutPrompt:
            return true
        case let .refused(state):
            jobs.confirmation.problem = state.approvalRefusal
            jobPanelAppeared()
            return false
        case .requireFreshPrompt:
            break
        }
        let attempt = UUID()
        let hostPublicKeyHex = activeConnectedHostPublicKeyHex
        let binding = activePairingBiometricBinding
        jobs.confirmation.problem = nil
        jobs.confirmation.attempt = attempt
        jobs.confirmation.promptToken = faceIDLockController.beginExternalBiometricPrompt()
        let reason = String(localized: "Confirm the button you chose on \(jobs.macName)")
        let task = Task { [macUnlockAuthenticator] in
            await macUnlockAuthenticator.checkPerson(
                forHostPublicKeyHex: hostPublicKeyHex,
                binding: binding,
                reason: reason
            )
        }
        jobs.confirmation.task = task
        let outcome = await task.value
        guard jobs.confirmation.attempt == attempt else { return false }
        if outcome == .authenticated {
            await refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex: hostPublicKeyHex)
        }
        let approved = outcome == .authenticated && context == askContext && pairingBiometrics == .same
        if approved, !isSceneActive {
            let end = ContinuousClock.now + .seconds(1)
            while !isSceneActive, jobs.confirmation.attempt == attempt, !Task.isCancelled, end > .now {
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        guard jobs.confirmation.attempt == attempt else { return false }
        finishWindowCheck(approved: approved)
        guard approved, !Task.isCancelled, isSceneActive, isEffectiveInputEnabled,
              askContext == context, jobs.board.dialog == dialog, !needsActionOnMac,
              inputBlockReason == nil, pairingBiometrics == .same else {
            if case let .refused(state) = biometricDecisionForMacAction {
                jobs.confirmation.problem = state.approvalRefusal
            } else {
                jobs.confirmation.problem = "Nothing was pressed. Check the question and try again."
            }
            jobPanelAppeared()
            return false
        }
        return true
    }
}
