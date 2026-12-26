import CoreProtocol
import Foundation

private struct OpenQuestion {
    private static let looksToBeStable = 3

    let id = UUID()
    let shown: DialogLook
    var look: DialogLook
    private var changes: Int
    private var equalLooks = 0
    private(set) var keepsChanging = false

    init(_ look: DialogLook, changes: Int = 0) {
        shown = look
        self.look = look
        self.changes = changes
    }

    var choices: DialogChoices {
        if case .buttons = shown.choices, keepsChanging { .openOnly(.keepsChanging) } else { shown.choices }
    }

    func seeing(_ next: DialogLook) -> Self {
        guard look.hasTheSameParts(as: next) else {
            return Self(next)
        }
        var question = self
        question.look = next
        guard look != next else {
            question.equalLooks += 1
            let isStable = question.equalLooks >= Self.looksToBeStable
            question.changes = isStable ? 0 : changes
            return isStable && keepsChanging ? Self(next) : question
        }
        question.equalLooks = 0
        question.changes += 1
        question.keepsChanging = keepsChanging || question.changes > 1
        return question.keepsChanging ? question : Self(next, changes: 1)
    }
}

public struct JobTracker: Sendable {
    static let looksToFinish = 3

    public let id: UUID
    private let app: String
    private var title = ""
    private var dialog: OpenQuestion?
    private var progress = JobProgress.notShown
    private var hasShownProgress = false
    private var looksWithNoProgress = 0
    private var isBarInAnotherWindow = false
    private var isQuestionInAnotherWindow = false
    public private(set) var state: JobState?

    public init(id: UUID, app: MenuApp) {
        self.id = id
        self.app = JobText(app.name).value
    }

    public var isOver: Bool {
        if case .ended = state?.phase { true } else { false }
    }

    public var dialogID: UUID? {
        dialog?.id
    }

    public func asks(_ dialogID: UUID) -> Bool {
        dialog?.id == dialogID
    }

    public func shownQuestion(_ dialogID: UUID) -> DialogLook? {
        guard let dialog, dialog.id == dialogID, !dialog.keepsChanging, dialog.look == dialog.shown else {
            return nil
        }
        return dialog.look
    }

    @discardableResult
    public mutating func take(_ look: JobLook) -> Bool {
        guard !isOver, let phase = phase(after: look),
              let next = try? JobState(id: id, app: app, title: title, phase: phase)
        else {
            return false
        }
        state = next
        return true
    }

    private mutating func phase(after look: JobLook) -> JobPhase? {
        switch look {
        case let .running(name, shown, isInAnotherWindow):
            title = name
            dialog = nil
            if let shown, shown != .notShown {
                isBarInAnotherWindow = isInAnotherWindow
            }
            return running(shown)
        case let .notVisible(name, shown):
            title = name
            guard dialog == nil || !isQuestionInAnotherWindow else {
                return nil
            }
            dialog = nil
            return running(shown == .notShown && isBarInAnotherWindow ? nil : shown)
        case let .asks(name, question, isInAnotherWindow):
            title = name
            isQuestionInAnotherWindow = isInAnotherWindow
            looksWithNoProgress = 0
            hasShownProgress = false
            return ask(question)
        case .windowClosed:
            return .ended(.windowClosed)
        case .appQuit:
            return .ended(.appQuit)
        case .accessNeeded:
            return .ended(.accessNeeded)
        case .notResponding:
            return state == nil ? .running(progress) : nil
        }
    }

    private mutating func running(_ shown: JobProgress?) -> JobPhase {
        guard let shown else {
            return .running(progress)
        }
        guard hasShownProgress, shown == .notShown || shown == .percent(100) else {
            progress = shown
            hasShownProgress = shown != .notShown
            looksWithNoProgress = 0
            return .running(shown)
        }
        looksWithNoProgress += 1
        return looksWithNoProgress < Self.looksToFinish ? .running(progress) : .ended(.finished)
    }

    private mutating func ask(_ question: DialogLook) -> JobPhase? {
        let open = dialog?.seeing(question) ?? OpenQuestion(question)
        dialog = open
        return (try? JobDialog(
            id: open.id,
            title: open.shown.title,
            message: open.shown.message,
            choices: open.choices
        )).map(JobPhase.asks)
    }
}
