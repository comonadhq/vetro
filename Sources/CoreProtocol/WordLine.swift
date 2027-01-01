import Foundation

public enum WordLineLimits {
    public static let maxMessageBytes = 4096
    public static let maxTextBytes = 2048
    public static let maxLanguageBytes = 35
}

/// One message of a Word Line. The codec is closed: it knows no message of a Session.
public protocol WordLineMessage: Equatable, Sendable {
    func encode() throws(ProtocolError) -> Data
    static func decode(_ bytes: Data) throws(ProtocolError) -> Self
    func replaces(_ earlier: Self) -> Bool
}

public struct HeardWords: Equatable, Sendable {
    public let sentence: UInt32
    public let text: String
    public let isFinal: Bool

    public init(sentence: UInt32, text: String, isFinal: Bool) throws(ProtocolError) {
        guard sentence > 0 else {
            throw .valueOutOfRange("sentence number out of range")
        }
        guard text.utf8.count <= WordLineLimits.maxTextBytes, !text.unicodeScalars.contains(where: \.isControl) else {
            throw .valueOutOfRange("heard words out of range")
        }
        self.sentence = sentence
        self.text = text
        self.isFinal = isFinal
    }

    public init?(sentence: UInt32, hearing text: String, isFinal: Bool) {
        var room = WordLineLimits.maxTextBytes
        let clipped = text.prefix { letter in
            room -= letter.utf8.count
            return room >= 0
        }
        let plain = String(String.UnicodeScalarView(clipped.unicodeScalars.map { $0.isControl ? " " : $0 }))
        try? self.init(sentence: sentence, text: plain, isFinal: isFinal)
    }
}

private extension Unicode.Scalar {
    var isControl: Bool {
        properties.generalCategory == .control
    }
}

public enum PhoneWords: WordLineMessage {
    public enum End: UInt8, CaseIterable, Sendable {
        case stopped = 1
        case left = 2
        case quiet = 3
        case noMicrophone = 4
        case fault = 5

        /// The Mac still uses the words that came before this end.
        public var keepsWords: Bool {
            switch self {
            case .stopped, .noMicrophone: true
            case .left, .quiet, .fault: false
            }
        }
    }

    case prepares
    case listens
    case hears(HeardWords)
    case closed(End)

    private enum Tag: UInt8 {
        case prepares = 1
        case listens = 2
        case hears = 3
        case closed = 4
    }

    public func encode() throws(ProtocolError) -> Data {
        var writer = BinaryWriter()
        switch self {
        case .prepares:
            writer.writeUInt8(Tag.prepares.rawValue)
        case .listens:
            writer.writeUInt8(Tag.listens.rawValue)
        case let .hears(words):
            writer.writeUInt8(Tag.hears.rawValue)
            writer.writeUInt32(words.sentence)
            writer.writeBool(words.isFinal)
            try writer.writeString(words.text, maxBytes: WordLineLimits.maxTextBytes)
        case let .closed(end):
            writer.writeUInt8(Tag.closed.rawValue)
            writer.writeUInt8(end.rawValue)
        }
        return writer.data
    }

    public static func decode(_ bytes: Data) throws(ProtocolError) -> Self {
        var reader = try BinaryReader(wordLineMessage: bytes)
        let raw = try reader.readUInt8()
        guard let tag = Tag(rawValue: raw) else {
            throw .unknownMessageTag(raw)
        }
        let message: Self
        switch tag {
        case .prepares:
            message = .prepares
        case .listens:
            message = .listens
        case .hears:
            let sentence = try reader.readUInt32()
            let isFinal = try reader.readBool()
            let text = try reader.readString(maxBytes: WordLineLimits.maxTextBytes)
            message = try .hears(HeardWords(sentence: sentence, text: text, isFinal: isFinal))
        case .closed:
            message = try .closed(reader.readCase())
        }
        try reader.ensureEmpty()
        return message
    }

    public func replaces(_ earlier: Self) -> Bool {
        switch (earlier, self) {
        case let (.hears(old), .hears(new)):
            switch (old.isFinal, new.isFinal) {
            case (true, true): old.sentence != new.sentence - 1
            case (true, false): false
            case (false, true): old.sentence <= new.sentence
            case (false, false): true
            }
        case let (.hears(old), .prepares), let (.hears(old), .listens):
            !old.isFinal
        case let (.hears, .closed(end)):
            !end.keepsWords
        case (.prepares, _), (.listens, _), (.closed, _):
            true
        }
    }
}

public enum MacEar: WordLineMessage {
    public enum Show: UInt8, CaseIterable, Sendable {
        case listening = 1
        case working = 2
        case lookAtMac = 3
        case askIsOff = 4
    }

    public enum End: UInt8, CaseIterable, Sendable {
        case stopped = 1
        case quiet = 2
        case locked = 3
        case passwordField = 4
        case viewOnly = 5
        case controlled = 6
        case lookAtMac = 7
    }

    public struct State: Equatable, Sendable {
        public let language: String
        public let sentence: UInt32
        /// The first sentence that takes no words from a sentence before it.
        public let dropsBefore: UInt32
        public let show: Show

        public init(
            language: String,
            sentence: UInt32,
            dropsBefore: UInt32 = 1,
            show: Show
        ) throws(ProtocolError) {
            let isPlain = language.utf8.allSatisfy { byte in
                switch byte {
                case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
                     UInt8(ascii: "0") ... UInt8(ascii: "9"), UInt8(ascii: "-"): true
                default: false
                }
            }
            guard isPlain, (1 ... WordLineLimits.maxLanguageBytes).contains(language.utf8.count) else {
                throw .valueOutOfRange("language out of range")
            }
            guard sentence > 0 else {
                throw .valueOutOfRange("sentence number out of range")
            }
            guard dropsBefore > 0, dropsBefore <= sentence else {
                throw .valueOutOfRange("dropped sentence out of range")
            }
            self.language = language
            self.sentence = sentence
            self.dropsBefore = dropsBefore
            self.show = show
        }
    }

    case state(State)
    case ended(End)

    private enum Tag: UInt8 {
        case state = 129
        case ended = 130
    }

    public func encode() throws(ProtocolError) -> Data {
        var writer = BinaryWriter()
        switch self {
        case let .state(state):
            writer.writeUInt8(Tag.state.rawValue)
            writer.writeUInt32(state.sentence)
            writer.writeUInt32(state.dropsBefore)
            writer.writeUInt8(state.show.rawValue)
            try writer.writeString(state.language, maxBytes: WordLineLimits.maxLanguageBytes)
        case let .ended(end):
            writer.writeUInt8(Tag.ended.rawValue)
            writer.writeUInt8(end.rawValue)
        }
        return writer.data
    }

    public static func decode(_ bytes: Data) throws(ProtocolError) -> Self {
        var reader = try BinaryReader(wordLineMessage: bytes)
        let raw = try reader.readUInt8()
        guard let tag = Tag(rawValue: raw) else {
            throw .unknownMessageTag(raw)
        }
        let message: Self
        switch tag {
        case .state:
            let sentence = try reader.readUInt32()
            let dropsBefore = try reader.readUInt32()
            let show: Show = try reader.readCase()
            let language = try reader.readString(maxBytes: WordLineLimits.maxLanguageBytes)
            message = try .state(State(
                language: language, sentence: sentence, dropsBefore: dropsBefore, show: show
            ))
        case .ended:
            message = try .ended(reader.readCase())
        }
        try reader.ensureEmpty()
        return message
    }

    public func replaces(_: Self) -> Bool {
        true
    }
}

private extension BinaryReader {
    init(wordLineMessage bytes: Data) throws(ProtocolError) {
        guard bytes.count <= WordLineLimits.maxMessageBytes else {
            throw .valueOutOfRange("word line message exceeds \(WordLineLimits.maxMessageBytes) bytes")
        }
        self.init(bytes)
    }

    mutating func readCase<Value: RawRepresentable<UInt8>>() throws(ProtocolError) -> Value {
        let raw = try readUInt8()
        guard let value = Value(rawValue: raw) else {
            throw .valueOutOfRange("unknown \(Value.self) \(raw)")
        }
        return value
    }
}
