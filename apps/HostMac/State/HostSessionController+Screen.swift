import Foundation

enum HostScreenCheck: Equatable, Sendable {
    case idle
    case running
    case failed
}

struct HostScreenServices {
    var check: ScreenAccessCheck?
    var place = ScreenPlace.present
    var questionTime: Duration = .seconds(2)
    var checkTime: Duration = .seconds(10)
    var now: @Sendable () -> Date = { Date() }
}

extension OpenMacPrompt {
    var canAskAboutTheScreen: Bool {
        prompt == .question && !supportsRemoteDialogAction
    }
}

extension HostSessionController {
    var screenRecordingPermission: HostPermissionStatus {
        sharing.screen.permission
    }

    var screenCheckLine: String {
        switch sharing.screenCheck {
        case .running: "Checking…"
        case .failed: "No picture. Try again."
        case .idle: VetroHost.screenCheckLine(for: sharing.screen, now: sharing.screenServices.now())
        }
    }

    func noteScreen(_ event: HostScreenEvent) {
        let next = hostScreenAccess(sharing.screen, after: event)
        guard next != sharing.screen else {
            return
        }
        sharing.screen = next
        switch next {
        case let .works(proof): sharing.settings.setScreenAnswer(.worked(proof))
        case .refused, .asking(wasRefused: true): sharing.settings.setScreenAnswer(.refused)
        case .switchOff, .asking(wasRefused: false): sharing.settings.setScreenAnswer(nil)
        case .notChecked, .switchOn: break
        }
    }

    func readScreenSwitch() {
        noteScreen(.switchRead(
            isOn: screenRecordingChecker.isScreenRecordingGranted(),
            hasAsked: sharing.settings.hasAskedForScreen
        ))
        let remembered = hostScreenAccess(
            sharing.screen,
            remembering: sharing.settings.screenAnswer,
            at: sharing.screenServices.place
        )
        if remembered != sharing.screen {
            sharing.screen = remembered
        }
    }

    func noteScreenWorked() {
        forgetFailedCheck()
        noteScreen(.captureWorked(ScreenProof(
            takenAt: sharing.screenServices.now(),
            place: sharing.screenServices.place
        )))
    }

    func noteScreenRefused() {
        forgetFailedCheck()
        readScreenSwitch()
        noteScreen(.captureRefused)
    }

    private func forgetFailedCheck() {
        if sharing.screenCheck == .failed {
            sharing.screenCheck = .idle
        }
    }

    func checkScreen() async {
        readScreenSwitch()
        guard sharing.screenCheck != .running, screenRecordingChecker.isScreenRecordingGranted() else {
            return
        }
        sharing.screenCheck = .running
        sharing.screenCheckTurn &+= 1
        let turn = sharing.screenCheckTurn
        let before = macPromptFinder.openPrompt()?.window
        let question = watchForTheScreenQuestion(after: before)
        let limit = Task { await endSilentCheck(turn, after: before, watchedBy: question) }
        let result = await sharing.screenServices.check?.take() ?? .failed
        question.cancel()
        limit.cancel()
        let isCurrent = sharing.screenCheckTurn == turn && sharing.screenCheck == .running
        if isCurrent {
            sharing.screenCheck = result == .failed ? .failed : .idle
        }
        switch result {
        case .worked: noteScreenWorked()
        case .refused: noteScreenRefused()
        case .failed: if isCurrent { noteScreen(.captureEnded) }
        }
    }

    func isChecking(for step: HostConnectStep) -> Bool {
        [.checkScreen, .askForScreenAgain].contains(step) && sharing.screenCheck == .running
    }

    func checkScreenIfDue() async {
        guard sharing.screen == .switchOn, sharing.settings.isScreenCheckDue else {
            return
        }
        sharing.settings.setIsScreenCheckDue(false)
        await checkScreen()
    }

    func watchForTheScreenQuestion() -> Task<Void, Never> {
        watchForTheScreenQuestion(after: macPromptFinder.openPrompt()?.window)
    }

    private func watchForTheScreenQuestion(after before: Int?) -> Task<Void, Never> {
        Task {
            while await (try? Task.sleep(for: sharing.screenServices.questionTime)) != nil, !Task.isCancelled {
                if hasScreenQuestion(after: before) {
                    readScreenSwitch()
                    noteScreen(.captureWaits)
                }
            }
        }
    }

    private func hasScreenQuestion(after before: Int?) -> Bool {
        guard let open = macPromptFinder.openPrompt() else {
            return false
        }
        return open.canAskAboutTheScreen && open.window != before
    }

    private func endSilentCheck(_ turn: UInt64, after before: Int?, watchedBy question: Task<Void, Never>) async {
        while await (try? Task.sleep(for: sharing.screenServices.checkTime)) != nil, !Task.isCancelled {
            guard sharing.screenCheckTurn == turn, sharing.screenCheck == .running else {
                return
            }
            if !hasScreenQuestion(after: before) {
                question.cancel()
                sharing.screenCheck = .failed
                noteScreen(.captureEnded)
                return
            }
        }
    }
}
