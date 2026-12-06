import Foundation

public enum MouseButton: UInt8, CaseIterable, Equatable, Sendable {
    case left = 0
    case right = 1
    case middle = 2
}

public struct KeyModifiers: OptionSet, Equatable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let shift = Self(rawValue: 1 << 0)
    public static let control = Self(rawValue: 1 << 1)
    public static let option = Self(rawValue: 1 << 2)
    public static let command = Self(rawValue: 1 << 3)
    public static let capsLock = Self(rawValue: 1 << 4)
}

public enum SystemAction: UInt8, CaseIterable, Equatable, Sendable {
    case spotlight = 1
    case missionControl = 2
    case spaceLeft = 3
    case spaceRight = 4
    case appSwitcher = 5
    case appExpose = 6
    case showDesktop = 7
    case showApps = 8
}

public enum InputEvent: Equatable, Sendable {
    public static let maxDictatedBytes = 4096

    case pointerMove(normalizedX: Float, normalizedY: Float)
    case pointerButton(button: MouseButton, isDown: Bool, normalizedX: Float, normalizedY: Float)
    case scroll(deltaX: Float, deltaY: Float, isPrecise: Bool)
    case key(scancode: UInt16, isDown: Bool, modifiers: KeyModifiers)
    case dictatedText(String)
    case systemAction(SystemAction)

    private enum Tag: UInt8 {
        case pointerMove = 1
        case pointerButton = 2
        case scroll = 3
        case key = 4
        case dictatedText = 5
        case systemAction = 6
    }

    public func encode() throws(ProtocolError) -> Data {
        var writer = BinaryWriter()
        switch self {
        case let .pointerMove(x, y):
            try Self.validateNormalized(x, label: "x")
            try Self.validateNormalized(y, label: "y")
            writer.writeUInt8(Tag.pointerMove.rawValue)
            writer.writeFloat(x)
            writer.writeFloat(y)
        case let .pointerButton(button, isDown, x, y):
            try Self.validateNormalized(x, label: "x")
            try Self.validateNormalized(y, label: "y")
            writer.writeUInt8(Tag.pointerButton.rawValue)
            writer.writeUInt8(button.rawValue)
            writer.writeBool(isDown)
            writer.writeFloat(x)
            writer.writeFloat(y)
        case let .scroll(dx, dy, isPrecise):
            guard dx.isFinite, dy.isFinite else {
                throw .valueOutOfRange("scroll delta must be finite")
            }
            writer.writeUInt8(Tag.scroll.rawValue)
            writer.writeFloat(dx)
            writer.writeFloat(dy)
            writer.writeBool(isPrecise)
        case let .key(scancode, isDown, modifiers):
            writer.writeUInt8(Tag.key.rawValue)
            writer.writeUInt16(scancode)
            writer.writeBool(isDown)
            writer.writeUInt8(modifiers.rawValue)
        case let .dictatedText(text):
            writer.writeUInt8(Tag.dictatedText.rawValue)
            try writer.writeString(text, maxBytes: Self.maxDictatedBytes)
        case let .systemAction(action):
            writer.writeUInt8(Tag.systemAction.rawValue)
            writer.writeUInt8(action.rawValue)
        }
        return writer.data
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var reader = BinaryReader(data)
        let rawTag = try reader.readUInt8()
        guard let tag = Tag(rawValue: rawTag) else {
            throw .unknownMessageTag(rawTag)
        }
        let event = try decodeBody(tag: tag, reader: &reader)
        try reader.ensureEmpty()
        return event
    }

    private static func decodeBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self {
        switch tag {
        case .pointerMove:
            let x = try reader.readFloat()
            let y = try reader.readFloat()
            try validateNormalized(x, label: "x")
            try validateNormalized(y, label: "y")
            return .pointerMove(normalizedX: x, normalizedY: y)
        case .pointerButton:
            let rawButton = try reader.readUInt8()
            guard let button = MouseButton(rawValue: rawButton) else {
                throw .valueOutOfRange("unknown mouse button \(rawButton)")
            }
            let isDown = try reader.readBool()
            let x = try reader.readFloat()
            let y = try reader.readFloat()
            try validateNormalized(x, label: "x")
            try validateNormalized(y, label: "y")
            return .pointerButton(button: button, isDown: isDown, normalizedX: x, normalizedY: y)
        case .scroll:
            let dx = try reader.readFloat()
            let dy = try reader.readFloat()
            let isPrecise = try reader.readBool()
            return .scroll(deltaX: dx, deltaY: dy, isPrecise: isPrecise)
        case .key:
            let scancode = try reader.readUInt16()
            let isDown = try reader.readBool()
            let rawModifiers = try reader.readUInt8()
            return .key(scancode: scancode, isDown: isDown, modifiers: KeyModifiers(rawValue: rawModifiers))
        case .dictatedText:
            return try .dictatedText(reader.readString(maxBytes: maxDictatedBytes))
        case .systemAction:
            let rawAction = try reader.readUInt8()
            guard let action = SystemAction(rawValue: rawAction) else {
                throw .valueOutOfRange("unknown system action \(rawAction)")
            }
            return .systemAction(action)
        }
    }

    private static func validateNormalized(_ value: Float, label: String) throws(ProtocolError) {
        guard value.isFinite, value >= 0, value <= 1 else {
            throw .valueOutOfRange("normalized \(label) must be within 0...1")
        }
    }
}
