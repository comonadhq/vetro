import Foundation

public struct WordLineBox<Message: WordLineMessage>: Equatable, Sendable {
    public private(set) var waiting: [Message] = []

    public init() {}

    public mutating func put(_ message: Message) {
        waiting.removeAll(where: message.replaces)
        waiting.append(message)
    }

    public mutating func take() -> Message? {
        waiting.isEmpty ? nil : waiting.removeFirst()
    }
}

/// The side of the Mac. It hears one sentence at a time and decides where a sentence ends.
public struct MacWordLine: Equatable, Sendable {
    public enum News: Equatable, Sendable {
        case opened
        case text(String)
        case finished(String)
        case closed(PhoneWords.End, Rest)
    }

    /// The words that no one used before the end: of the sentence that the Mac cut, and of the sentence after it.
    public struct Rest: Equatable, Sendable {
        public let cut: String?
        public let newest: String

        public init(cut: String? = nil, newest: String = "") {
            (self.cut, self.newest) = (cut, newest)
        }
    }

    private enum Phase {
        case waits, open, ended
    }

    private struct CutSentence: Equatable {
        let sentence: UInt32
        let text: String
    }

    public private(set) var sentence: UInt32 = 1
    public private(set) var dropsBefore: UInt32 = 1
    public private(set) var text = ""
    private var phase = Phase.waits
    private var last: CutSentence?

    public init() {}

    public var isMicrophoneOpen: Bool {
        phase == .open
    }

    public var rest: Rest {
        Rest(cut: last?.text, newest: text)
    }

    public mutating func hear(_ message: PhoneWords) -> News? {
        guard phase != .ended else {
            return nil
        }
        switch message {
        case .prepares:
            return nil
        case .listens:
            return open()
        case let .hears(words):
            let opened = open()
            let heard = hear(words)
            return opened ?? heard
        case let .closed(end):
            let rest = rest
            self.end()
            return .closed(end, rest)
        }
    }

    public mutating func cut() {
        last = CutSentence(sentence: sentence, text: text)
        next()
    }

    public mutating func drop() {
        last = nil
        next()
        dropsBefore = sentence
    }

    public mutating func giveUp() -> String? {
        defer { last = nil }
        return last?.text
    }

    public mutating func end() {
        phase = .ended
        (text, last) = ("", nil)
    }

    private mutating func open() -> News? {
        guard phase == .waits else {
            return nil
        }
        phase = .open
        return .opened
    }

    private mutating func hear(_ words: HeardWords) -> News? {
        if let last, words.sentence == last.sentence {
            guard words.isFinal else {
                return nil
            }
            self.last = nil
            return .finished(words.text)
        }
        guard words.sentence == sentence, words.text != text else {
            return nil
        }
        text = words.text
        return last == nil ? .text(text) : nil
    }

    private mutating func next() {
        sentence += 1
        text = ""
    }
}

/// The side of the phone. The Mac can move the sentence, change the state or end the line. It cannot open a microphone.
public struct PhoneWordLine: Equatable, Sendable {
    public enum Effect: Equatable, Sendable {
        case openMicrophone(language: String)
        case cut
        case drop
        case closed(MacEar.End)
    }

    public private(set) var show: MacEar.Show?
    public private(set) var sentence: UInt32 = 1
    private var language: String?
    private var hasEnded = false

    public init() {}

    public mutating func hear(_ message: MacEar) -> [Effect] {
        guard !hasEnded else {
            return []
        }
        switch message {
        case let .ended(end):
            return close(end)
        case let .state(state):
            return hear(state)
        }
    }

    public mutating func end() {
        hasEnded = true
    }

    private mutating func hear(_ state: MacEar.State) -> [Effect] {
        guard let language else {
            (show, sentence) = (state.show, state.sentence)
            guard state.show != .askIsOff else {
                return []
            }
            self.language = state.language
            return [.openMicrophone(language: state.language)]
        }
        guard state.show != .askIsOff, state.language == language else {
            return close(.lookAtMac)
        }
        guard state.sentence >= sentence else {
            return []
        }
        show = state.show
        guard state.sentence > sentence else {
            return []
        }
        let keepsWords = sentence >= state.dropsBefore
        sentence = state.sentence
        return [keepsWords ? .cut : .drop]
    }

    private mutating func close(_ end: MacEar.End) -> [Effect] {
        hasEnded = true
        return [.closed(end)]
    }
}
