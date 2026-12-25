import Foundation

public enum JobSignal: Equatable, Sendable {
    case question
    case finished
    case closed
    case problem
}

public struct JobBoard: Equatable, Sendable {
    public private(set) var followedID: UUID?
    public private(set) var state: JobState?
    public private(set) var alerts = 0
    public private(set) var waitingFor: UUID?
    public private(set) var isLate = false
    public private(set) var result: JobAnswerResult?
    public private(set) var isLost = false
    private var sign: UInt64?
    private var waitsForPress = false
    private var pressedID: UUID?

    public init() {}

    public var dialog: JobDialog? {
        asked?.id == pressedID ? nil : asked
    }

    public var isAnswered: Bool {
        asked != nil && dialog == nil
    }

    public var signal: JobSignal? {
        guard !isLost else {
            return .problem
        }
        return switch state?.phase {
        case .running, nil: nil
        case .asks: .question
        case .ended(.finished): .finished
        case .ended(.windowClosed): .closed
        case .ended(.appQuit), .ended(.notAllowedNow), .ended(.noWindow), .ended(.accessNeeded),
             .ended(.notResponding): .problem
        }
    }

    private var asked: JobDialog? {
        guard !isLost, case let .asks(dialog) = state?.phase else {
            return nil
        }
        return dialog
    }

    public var isOver: Bool {
        if case .ended = state?.phase { true } else { isLost }
    }

    public mutating func follow(_ id: UUID) {
        self = Self()
        followedID = id
    }

    public mutating func receive(_ next: JobState) {
        guard next.id == followedID, !isOver else {
            return
        }
        let earlier = asked
        state = next
        pressedID = nil
        if asked?.choices != earlier?.choices {
            result = nil
        }
        if isOver || asked != nil && asked?.id != earlier?.id {
            alerts += 1
            result = nil
            sign = nil
            endWait()
        }
    }

    public mutating func receiveSign(_ number: UInt64, for dialogID: UUID) {
        if asked?.id == dialogID {
            sign = number
        }
    }

    public mutating func startAnswer(_ action: JobAction, to dialogID: UUID, revision: UInt64?) -> JobAnswer? {
        guard let followedID, let dialog, dialog.id == dialogID, waitingFor == nil, isOffered(action, by: dialog) else {
            return nil
        }
        guard let revision, let sign else {
            result = .notReady
            return nil
        }
        result = nil
        waitingFor = dialogID
        waitsForPress = action != .open
        return try? JobAnswer(
            jobID: followedID,
            dialogID: dialogID,
            surfaceRevision: revision,
            sign: sign,
            action: action
        )
    }

    public mutating func receiveResult(_ next: JobAnswerResult, for dialogID: UUID) {
        guard waitingFor == dialogID else {
            return
        }
        pressedID = next == .done && waitsForPress ? dialogID : nil
        result = next
        endWait()
    }

    public mutating func noteNoReply(for dialogID: UUID) {
        isLate = waitingFor == dialogID
    }

    public mutating func loseSession(isNews: Bool) {
        guard followedID != nil, !isOver else {
            return
        }
        isLost = true
        followedID = nil
        endWait()
        if isNews {
            alerts += 1
        }
    }

    public mutating func close() {
        self = Self()
    }

    private mutating func endWait() {
        waitingFor = nil
        isLate = false
    }

    private func isOffered(_ action: JobAction, by dialog: JobDialog) -> Bool {
        switch (action, dialog.choices) {
        case (.open, _):
            true
        case let (.press(button), .buttons(buttons)):
            buttons.indices.contains(Int(button)) && buttons[Int(button)].isEnabled
        case (.press, .openOnly):
            false
        }
    }
}
