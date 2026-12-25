import Foundation

public enum JobWireLimits {
    public static let maxNameBytes = 256
    public static let maxMessageBytes = 1024
    public static let buttonCount = 1 ... 6
}

public struct JobText: Equatable, Sendable {
    public let value: String
    public let isCut: Bool

    public init(_ text: String, maxBytes: Int = JobWireLimits.maxNameBytes, keepsLines: Bool = false) {
        let plain = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            Self.isPlain(scalar) || (keepsLines && scalar == "\n") ? scalar : " "
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        var cut = plain
        while cut.utf8.count > maxBytes {
            cut.removeLast()
        }
        value = cut
        isCut = cut.count < plain.count
    }

    static func validate(_ text: String, maxBytes: Int, keepsLines: Bool = false) throws(ProtocolError) {
        guard text.utf8.count <= maxBytes,
              text.unicodeScalars.allSatisfy({ isPlain($0) || (keepsLines && $0 == "\n") })
        else {
            throw .valueOutOfRange("job text out of range")
        }
    }

    private static func isPlain(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: false
        case .format: !scalar.properties.isBidiControl
        default: true
        }
    }
}

public enum JobProgress: Equatable, Sendable {
    case notShown
    case working
    case percent(UInt8)
}

public struct DialogButton: Equatable, Sendable {
    public let title: String
    public let isEnabled: Bool

    public init(title: String, isEnabled: Bool) throws(ProtocolError) {
        guard !title.isEmpty else {
            throw .valueOutOfRange("dialog button with no title")
        }
        try JobText.validate(title, maxBytes: JobWireLimits.maxNameBytes)
        self.title = title
        self.isEnabled = isEnabled
    }
}

public enum DialogOpenReason: UInt8, CaseIterable, Equatable, Sendable {
    case needsMore = 1
    case protectedApp = 2
    case notShown = 3
    case tooLong = 4
    case keepsChanging = 5
}

public enum DialogChoices: Equatable, Sendable {
    case buttons([DialogButton])
    case openOnly(DialogOpenReason)
}

public struct JobDialog: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let message: String
    public let choices: DialogChoices

    public init(id: UUID, title: String, message: String, choices: DialogChoices) throws(ProtocolError) {
        try JobText.validate(title, maxBytes: JobWireLimits.maxNameBytes)
        try JobText.validate(message, maxBytes: JobWireLimits.maxMessageBytes, keepsLines: true)
        if case let .buttons(buttons) = choices, !JobWireLimits.buttonCount.contains(buttons.count) {
            throw .valueOutOfRange("dialog button count out of range")
        }
        self.id = id
        self.title = title
        self.message = message
        self.choices = choices
    }
}

public enum JobEnd: UInt8, CaseIterable, Equatable, Sendable {
    case finished = 1
    case windowClosed = 2
    case appQuit = 3
    case notAllowedNow = 4
    case noWindow = 5
    case accessNeeded = 6
    case notResponding = 7
}

public enum JobPhase: Equatable, Sendable {
    case running(JobProgress)
    case asks(JobDialog)
    case ended(JobEnd)
}

public struct JobState: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let app: String
    public let title: String
    public let phase: JobPhase

    public init(id: UUID, app: String, title: String, phase: JobPhase) throws(ProtocolError) {
        try JobText.validate(app, maxBytes: JobWireLimits.maxNameBytes)
        try JobText.validate(title, maxBytes: JobWireLimits.maxNameBytes)
        if case .running(.percent(101...)) = phase {
            throw .valueOutOfRange("job percent out of range")
        }
        self.id = id
        self.app = app
        self.title = title
        self.phase = phase
    }

    public var withoutNames: Self? {
        let quiet: JobPhase? = switch phase {
        case .running, .ended:
            phase
        case let .asks(dialog):
            (try? JobDialog(id: dialog.id, title: "", message: "", choices: .openOnly(.notShown))).map(JobPhase.asks)
        }
        return quiet.flatMap { try? Self(id: id, app: app, title: "", phase: $0) }
    }
}

public enum JobAction: Equatable, Sendable {
    case press(button: UInt8)
    case open
}

public struct JobAnswer: Equatable, Sendable {
    public let jobID: UUID
    public let dialogID: UUID
    public let surfaceRevision: UInt64
    public let sign: UInt64
    public let action: JobAction

    public init(
        jobID: UUID,
        dialogID: UUID,
        surfaceRevision: UInt64,
        sign: UInt64,
        action: JobAction
    ) throws(ProtocolError) {
        if case let .press(button) = action, Int(button) >= JobWireLimits.buttonCount.upperBound {
            throw .valueOutOfRange("dialog button out of range")
        }
        self.jobID = jobID
        self.dialogID = dialogID
        self.surfaceRevision = surfaceRevision
        self.sign = sign
        self.action = action
    }
}

public enum JobRequest: Equatable, Sendable {
    case follow(id: UUID)
    case stop(id: UUID)
    case answer(JobAnswer)
}

public enum JobAnswerResult: Equatable, Sendable {
    case done
    case unconfirmed
    case dialogChanged
    case buttonOff
    case inputBlocked(InputBlockReason)
    case notReady
    case failed
}
