public enum SpeechPause: Equatable, Sendable {
    case complete, open, unfinished

    public var duration: Duration {
        switch self {
        case .complete: .milliseconds(360)
        case .open: .milliseconds(1100)
        case .unfinished: .milliseconds(2100)
        }
    }

    private static let hanging = Set("""
    then and to into open type on the a an my in for with of but or not no nope
    wait sorry actually rather meant hey vetro
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    public static let steadyText = Duration.milliseconds(120)

    public func isOver(audio: Duration?, text: Duration) -> Bool {
        text >= duration || audio.map { $0 >= duration && text >= Self.steadyText } == true
    }

    public init(after spoken: String, knows isCommand: (String) -> Bool) {
        let words = spoken.trimmingWhitespace().folded().replacing(/[.!?,]+$/, with: "")
        let last = words.split(separator: " ").last.map(String.init) ?? ""
        let dictation = /(?:^|\s)(?:type|write|saying|says|note|text|fill|email|message|subject|add|about|look up)\b/
        if words.isEmpty || Self.hanging.contains(last) || words.hasSuffix("show me") {
            self = .unfinished
        } else if words.contains(dictation) || !isCommand(words) {
            self = .open
        } else {
            self = .complete
        }
    }
}
