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
        sharing.screenPictureCount &+= 1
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
        let pictures = sharing.screenPictureCount
        let before = questionsAboutOtherThings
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
        case .worked:
            noteScreenWorked()
            await showThePictureInTheSession()
        case .refused: if sharing.screenPictureCount == pictures { noteScreenRefused() }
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

    func checkScreenFromTheMenu() async {
        guard !sharing.setup.isOpen, activeSessionID == nil, needsACheckToday else {
            return
        }
        await checkScreen()
    }

    private var needsACheckToday: Bool {
        switch sharing.screen {
        case .switchOn: true
        case let .works(proof): !Calendar.current.isDate(proof.takenAt, inSameDayAs: sharing.screenServices.now())
        case .notChecked, .switchOff, .asking, .refused: false
        }
    }

    func watchForTheScreenQuestion() -> Task<Void, Never> {
        watchForTheScreenQuestion(after: questionsAboutOtherThings)
    }

    private var questionsAboutOtherThings: Set<Int> {
        sharing.screen.isAsking ? [] : macPromptFinder.screenQuestions()
    }

    private func watchForTheScreenQuestion(after before: Set<Int>) -> Task<Void, Never> {
        Task {
            while await (try? Task.sleep(for: sharing.screenServices.questionTime)) != nil, !Task.isCancelled {
                if hasScreenQuestion(after: before) {
                    readScreenSwitch()
                    noteScreen(.captureWaits)
                }
            }
        }
    }

    private func hasScreenQuestion(after before: Set<Int>) -> Bool {
        !macPromptFinder.screenQuestions().isSubset(of: before)
    }

    private func endSilentCheck(_ turn: UInt64, after before: Set<Int>, watchedBy question: Task<Void, Never>) async {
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
