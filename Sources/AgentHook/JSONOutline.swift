import Foundation

struct JSONMember: Sendable {
    let key: String?
    let range: Range<Int>
    let value: JSONNode
}

struct JSONNode: Sendable {
    enum Kind: Sendable {
        case object([JSONMember])
        case array([JSONMember])
        case string(String)
        case other
    }

    let kind: Kind
    let range: Range<Int>

    var members: [JSONMember] {
        switch kind {
        case let .object(members), let .array(members): members
        case .string, .other: []
        }
    }

    func value(for key: String) -> JSONNode? {
        guard case let .object(members) = kind else {
            return nil
        }
        return members.first { $0.key == key }?.value
    }

    var text: String? {
        if case let .string(text) = kind { text } else { nil }
    }
}

struct JSONOutline {
    private let bytes: [UInt8]
    private var cursor = 0

    static func read(_ data: Data) -> JSONNode? {
        guard String(data: data, encoding: .utf8) != nil,
              data.first == UInt8(ascii: "{") || data.first.map(isSpace) == true,
              (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
        else {
            return nil
        }
        var outline = Self(bytes: Array(data))
        outline.skipSpace()
        return outline.value()
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || (0x09 ... 0x0D).contains(byte)
    }

    private var next: UInt8? {
        cursor < bytes.count ? bytes[cursor] : nil
    }

    private mutating func skipSpace() {
        while next.map(Self.isSpace) == true {
            cursor += 1
        }
    }

    private mutating func value() -> JSONNode? {
        switch next {
        case UInt8(ascii: "{"): container(end: UInt8(ascii: "}"), hasKeys: true)
        case UInt8(ascii: "["): container(end: UInt8(ascii: "]"), hasKeys: false)
        case UInt8(ascii: "\""): string()
        default: literal()
        }
    }

    private mutating func container(end: UInt8, hasKeys: Bool) -> JSONNode? {
        let start = cursor
        var members: [JSONMember] = []
        cursor += 1
        skipSpace()
        while let byte = next, byte != end {
            let memberStart = cursor
            var key: String?
            if hasKeys {
                key = string()?.text
                skipSpace()
                cursor += 1
                skipSpace()
            }
            guard let value = value() else {
                return nil
            }
            members.append(JSONMember(key: key, range: memberStart ..< cursor, value: value))
            skipSpace()
            if next == UInt8(ascii: ",") {
                cursor += 1
                skipSpace()
            }
        }
        cursor += 1
        return JSONNode(kind: hasKeys ? .object(members) : .array(members), range: start ..< cursor)
    }

    private mutating func string() -> JSONNode? {
        let start = cursor
        cursor += 1
        while let byte = next, byte != UInt8(ascii: "\"") {
            cursor += byte == UInt8(ascii: "\\") ? 2 : 1
        }
        cursor += 1
        guard cursor <= bytes.count else {
            return nil
        }
        let list = Data("[".utf8 + bytes[start ..< cursor] + "]".utf8)
        let text = try? JSONDecoder().decode([String].self, from: list).first
        return text.map { JSONNode(kind: .string($0), range: start ..< cursor) }
    }

    private mutating func literal() -> JSONNode? {
        let start = cursor
        while let byte = next, !Self.isSpace(byte), !",]}".utf8.contains(byte) {
            cursor += 1
        }
        return start < cursor ? JSONNode(kind: .other, range: start ..< cursor) : nil
    }
}
