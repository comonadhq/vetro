import CoreProtocol
import Foundation
import Testing

@Suite("Job Board Tests")
struct JobBoardTests {
    private let id = UUID()

    @Test("One question gives one alert, and the end gives one [control:job-one-alert]")
    func oneAlertForEachEvent() throws {
        var board = try following(.running(.percent(1)))
        #expect(board.alerts == 0)
        let dialog = try dialog()
        for _ in 0 ..< 3 {
            try board.receive(state(.asks(dialog)))
        }
        #expect(board.alerts == 1)
        try board.receive(state(.asks(JobDialog(
            id: dialog.id, title: "", message: "", choices: .openOnly(.notShown)
        ))))
        #expect(board.alerts == 1)
        try board.receive(state(.running(.percent(2))))
        try board.receive(state(.ended(.finished)))
        try board.receive(state(.ended(.finished)))
        try board.receive(state(.running(.percent(3))))
        #expect(board.alerts == 2)
        #expect(board.isOver)
    }

    @Test("Only an offered button of the shown question gives an answer [control:job-offered-button]")
    func onlyAnOfferedButton() throws {
        let dialog = try dialog()
        var board = try following(.asks(dialog))
        let refused: [(JobAction, UUID)] = [
            (.press(button: 1), dialog.id), (.press(button: 2), dialog.id), (.press(button: 0), UUID())
        ]
        for (action, question) in refused {
            #expect(board.startAnswer(action, to: question, revision: 7) == nil)
        }
        let answer = try JobAnswer(jobID: id, dialogID: dialog.id, surfaceRevision: 7, action: .press(button: 0))
        #expect(board.startAnswer(.press(button: 0), to: dialog.id, revision: 7) == answer)
        #expect(board.startAnswer(.open, to: dialog.id, revision: 7) == nil)

        board.receiveResult(.dialogChanged, for: UUID())
        #expect(board.waitingFor == dialog.id)
        board.noteNoReply(for: dialog.id)
        #expect(board.isLate)
        #expect(board.startAnswer(.press(button: 0), to: dialog.id, revision: 7) == nil)
        board.receiveResult(.notReady, for: dialog.id)
        #expect(board.result == .notReady)
        #expect(!board.isLate)
        #expect(board.startAnswer(.open, to: dialog.id, revision: 8) != nil)

        var closed = try following(.asks(JobDialog(
            id: dialog.id, title: "", message: "", choices: .openOnly(.needsMore)
        )))
        #expect(closed.startAnswer(.press(button: 0), to: dialog.id, revision: 7) == nil)
        #expect(closed.startAnswer(.open, to: dialog.id, revision: 7) != nil)
    }

    @Test("A pressed question goes away until the Mac sends it again [control:job-pressed-question]")
    func pressedQuestionGoesAway() throws {
        let dialog = try dialog()
        for (action, showsQuestion) in [(JobAction.press(button: 0), false), (.open, true)] {
            var board = try following(.asks(dialog))
            _ = board.startAnswer(action, to: dialog.id, revision: 7)
            board.receiveResult(.done, for: dialog.id)
            #expect((board.dialog != nil) == showsQuestion)

            try board.receive(state(.asks(dialog)))
            #expect(board.dialog == dialog)
            #expect(board.alerts == 1)
        }
    }

    @Test("The buttons that come back take the old result away [control:job-new-choices]")
    func newChoicesTakeTheResultAway() throws {
        let dialog = try dialog()
        var board = try following(.asks(JobDialog(
            id: dialog.id, title: "", message: "", choices: .openOnly(.notShown)
        )))
        _ = board.startAnswer(.open, to: dialog.id, revision: 7)
        board.receiveResult(.notReady, for: dialog.id)
        try board.receive(state(.asks(dialog)))

        #expect(board.result == nil)
        #expect(board.alerts == 1)
    }

    @Test("Each kind of news has its own signal [control:job-signal]")
    func eachKindOfNewsHasItsSignal() throws {
        let ends: [JobEnd: JobSignal] = [.finished: .finished, .windowClosed: .closed]
        for end in JobEnd.allCases {
            #expect(try following(.ended(end)).signal == ends[end] ?? .problem, "\(end)")
        }
        #expect(try following(.asks(dialog())).signal == .question)
        var board = try following(.running(.working))
        #expect(board.signal == nil)
        board.loseSession(isNews: true)
        #expect(board.signal == .problem)
    }

    @Test("A lost Session ends the job with no answer possible [control:job-lost]")
    func lostSession() throws {
        let dialog = try dialog()
        var board = try following(.asks(dialog))
        var stopped = board
        stopped.loseSession(isNews: false)
        #expect(stopped.isLost && stopped.alerts == 1)
        board.loseSession(isNews: true)

        #expect(board.isLost && board.isOver)
        #expect(board.alerts == 2)
        #expect(board.dialog == nil)
        #expect(board.startAnswer(.open, to: dialog.id, revision: 1) == nil)
        try board.receive(state(.running(.working)))
        #expect(board.isLost)

        var over = try following(.ended(.finished))
        over.loseSession(isNews: true)
        #expect(!over.isLost)
        var idle = JobBoard()
        idle.loseSession(isNews: true)
        #expect(!idle.isLost)
    }

    private func following(_ phase: JobPhase) throws -> JobBoard {
        var board = JobBoard()
        board.follow(id)
        try board.receive(state(phase))
        return board
    }

    private func state(_ phase: JobPhase) throws -> JobState {
        try JobState(id: id, app: "Film", title: "Garden", phase: phase)
    }

    private func dialog() throws -> JobDialog {
        try JobDialog(id: UUID(), title: "Replace?", message: "", choices: .buttons([
            DialogButton(title: "Replace", isEnabled: true), DialogButton(title: "Keep Both", isEnabled: false)
        ]))
    }
}
