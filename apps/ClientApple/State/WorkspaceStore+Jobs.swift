import CoreProtocol
import Foundation
import SwiftUI

struct ClientJobs {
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
        jobs.isPanelOpen && jobBoard?.dialog != nil
    }

    var isAnswerPanelOpen: Bool {
        isApprovalPanelOpen || isJobPanelOpen || isAskPanelOpen
    }

    func followFrontWindow() async {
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
            guard dialog?.id != earlier?.id || dialog?.choices != earlier?.choices else {
                return
            }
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
        guard jobBoard?.dialog != nil else {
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
        showJobPanel(false)
    }

    func jobPanelAppeared(at now: ContinuousClock.Instant = .now) {
        jobs.answersFrom = now + ClientApprovals.settlingTime
    }

    func answerJob(_ action: JobAction, to dialogID: UUID) async {
        guard isJobPanelOpen, let start = jobs.answersFrom, start <= .now else {
            return
        }
        let answer = jobs.board.startAnswer(action, to: dialogID, revision: readyInputSurfaceRevision)
        guard let answer else {
            if jobs.board.result == .notReady {
                showJobResult()
            }
            return
        }
        jobs.hasChanged = false
        limitJobAnswer { $0.jobs.board.noteNoReply(for: dialogID) }
        if await !sendControlMessageChecked(.jobRequest(.answer(answer))) {
            finishJobAnswer(.notReady, for: dialogID)
        }
    }

    func endJobOfSession(isNews: Bool) {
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
