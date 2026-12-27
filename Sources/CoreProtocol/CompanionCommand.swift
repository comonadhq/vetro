import Foundation

public enum CompanionCommand: Equatable, Sendable {
    public static let applicationID = "com.openai.codex"

    case open
    case shortcut(ShortcutKeyStroke)
    case insert(field: UInt32, AskText)

    public static func canOpen(with key: ShortcutKeyStroke) -> Bool {
        let letterOrSpace = switch key.scancode {
        case 0 ... 9, 11 ... 17, 31, 32, 34, 35, 37, 38, 40, 45, 46, 49: true
        default: false
        }
        return letterOrSpace
            && key.modifiers.isSubset(of: [.command, .control, .option, .shift])
            && !key.modifiers.isDisjoint(with: [.command, .control, .option])
    }

    func encode(into writer: inout BinaryWriter) throws(ProtocolError) {
        switch self {
        case .open:
            writer.writeUInt8(1)
        case let .shortcut(key):
            guard Self.canOpen(with: key) else { throw .valueOutOfRange("invalid assistant shortcut") }
            writer.writeUInt8(2)
            writer.writeUInt16(key.scancode)
            writer.writeUInt8(key.modifiers.rawValue)
        case let .insert(field, words):
            writer.writeUInt8(3)
            writer.writeUInt32(field)
            try writer.writeString(words.value, maxBytes: AskWireLimits.maxRequestBytes)
        }
    }

    static func decode(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        switch try reader.readUInt8() {
        case 1:
            return .open
        case 2:
            let key = try ShortcutKeyStroke(
                scancode: reader.readUInt16(), modifiers: KeyModifiers(rawValue: reader.readUInt8())
            )
            guard canOpen(with: key) else { throw .valueOutOfRange("invalid assistant shortcut") }
            return .shortcut(key)
        case 3:
            let field = try reader.readUInt32()
            return try .insert(field: field, AskText(reader.readString(maxBytes: AskWireLimits.maxRequestBytes)))
        default:
            throw .valueOutOfRange("unknown assistant command")
        }
    }
}

public enum CompanionResult: UInt8, CaseIterable, Equatable, Sendable {
    case opened = 1
    case shortcutSent = 2
    case inserted = 3
    case notInstalled = 4
    case blocked = 5
    case needsField = 6
    case failed = 7
    case unconfirmed = 8
}
