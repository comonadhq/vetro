import Foundation

public enum MouseButton: UInt8, CaseIterable, Equatable, Sendable {
    case left = 0
    case right = 1
    case middle = 2
    case back = 3
    case forward = 4
}

public struct KeyModifiers: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let shift = Self(rawValue: 1 << 0)
    public static let control = Self(rawValue: 1 << 1)
    public static let option = Self(rawValue: 1 << 2)
    public static let command = Self(rawValue: 1 << 3)
    public static let capsLock = Self(rawValue: 1 << 4)

    static let all: Self = [.shift, .control, .option, .command, .capsLock]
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
    case brightnessDown = 9
    case brightnessUp = 10
    case mediaPrevious = 11
    case mediaPlayPause = 12
    case mediaNext = 13
    case volumeMute = 14
    case volumeDown = 15
    case volumeUp = 16
}

public enum ScrollPhase: UInt8, CaseIterable, Equatable, Sendable {
    case began = 1
    case changed = 2
    case ended = 3
    case cancelled = 4
    case mayBegin = 5
}

public enum ScrollMomentumPhase: UInt8, CaseIterable, Equatable, Sendable {
    case began = 1
    case changed = 2
    case ended = 3
}

public enum ScrollGesturePhase: Equatable, Sendable {
    case none
    case active(ScrollPhase)
    case momentum(ScrollMomentumPhase)

    public var scrollPhaseByte: UInt8 {
        switch self {
        case let .active(phase):
            phase.rawValue
        case .none, .momentum:
            0
        }
    }

    public var momentumPhaseByte: UInt8 {
        switch self {
        case let .momentum(phase):
            phase.rawValue
        case .none, .active:
            0
        }
    }

    static func decode(scrollByte: UInt8, momentumByte: UInt8) throws(ProtocolError) -> Self {
        switch (scrollByte, momentumByte) {
        case (0, 0):
            return .none
        case let (rawPhase, 0):
            guard let phase = ScrollPhase(rawValue: rawPhase) else {
                throw .valueOutOfRange("unknown scroll phase \(rawPhase)")
            }
            return .active(phase)
        case let (0, rawMomentum):
            guard let momentum = ScrollMomentumPhase(rawValue: rawMomentum) else {
                throw .valueOutOfRange("unknown scroll momentum phase \(rawMomentum)")
            }
            return .momentum(momentum)
        default:
            throw .valueOutOfRange("scroll cannot carry active and momentum phase together")
        }
    }
}

public enum ContentZoomPhase: UInt8, CaseIterable, Equatable, Sendable {
    case began = 1
    case changed = 2
    case ended = 3
    case cancelled = 4
}

public enum InputEvent: Equatable, Sendable {
    public static let maxDictatedBytes = 4096
    public static let maxTypedDeletes: UInt16 = 1024

    case pointerMove(normalizedX: Float, normalizedY: Float)
    case pointerButton(button: MouseButton, isDown: Bool, normalizedX: Float, normalizedY: Float)
    case scroll(deltaX: Float, deltaY: Float, isPrecise: Bool, phase: ScrollGesturePhase = .none)
    case key(scancode: UInt16, isDown: Bool, modifiers: KeyModifiers, names: KeyName = .position)
    case dictatedText(String)
    case systemAction(SystemAction)
    case contentZoom(phase: ContentZoomPhase, magnificationDelta: Float)
    case typedText(String, deleting: UInt16 = 0)
    case device(DeviceInput)

    private enum Tag: UInt8 {
        case pointerMove = 1
        case pointerButton = 2
        case scroll = 3
        case key = 4
        case dictatedText = 5
        case systemAction = 6
        case contentZoom = 7
        case typedText = 8
        case labelKey = 9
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
        case let .scroll(dx, dy, isPrecise, phase):
            guard dx.isFinite, dy.isFinite else {
                throw .valueOutOfRange("scroll delta must be finite")
            }
            writer.writeUInt8(Tag.scroll.rawValue)
            writer.writeFloat(dx)
            writer.writeFloat(dy)
            writer.writeBool(isPrecise)
            writer.writeUInt8(phase.scrollPhaseByte)
            writer.writeUInt8(phase.momentumPhaseByte)
        case let .key(scancode, isDown, modifiers, names):
            try Self.validateKey(scancode, modifiers: modifiers, names: names)
            writer.writeUInt8((names == .position ? Tag.key : .labelKey).rawValue)
            writer.writeUInt16(scancode)
            writer.writeBool(isDown)
            writer.writeUInt8(modifiers.rawValue)
        case let .dictatedText(text):
            writer.writeUInt8(Tag.dictatedText.rawValue)
            try writer.writeString(text, maxBytes: Self.maxDictatedBytes)
        case let .systemAction(action):
            writer.writeUInt8(Tag.systemAction.rawValue)
            writer.writeUInt8(action.rawValue)
        case let .contentZoom(phase, magnificationDelta):
            guard magnificationDelta.isFinite else {
                throw .valueOutOfRange("magnification delta must be finite")
            }
            writer.writeUInt8(Tag.contentZoom.rawValue)
            writer.writeUInt8(phase.rawValue)
            writer.writeFloat(magnificationDelta)
        case let .typedText(text, deleteCount):
            try Self.validateTyped(text, deleting: deleteCount)
            writer.writeUInt8(Tag.typedText.rawValue)
            writer.writeUInt16(deleteCount)
            try writer.writeString(text, maxBytes: Self.maxDictatedBytes)
        case let .device(input):
            try input.encode(into: &writer)
        }
        return writer.data
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var reader = BinaryReader(data)
        let rawTag = try reader.readUInt8()
        if let deviceTag = DeviceInput.Tag(rawValue: rawTag) {
            let input = try DeviceInput.decode(tag: deviceTag, reader: &reader)
            try reader.ensureEmpty()
            return .device(input)
        }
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
            let rawPhase = try reader.readUInt8()
            let rawMomentum = try reader.readUInt8()
            let phase = try ScrollGesturePhase.decode(scrollByte: rawPhase, momentumByte: rawMomentum)
            return .scroll(deltaX: dx, deltaY: dy, isPrecise: isPrecise, phase: phase)
        case .key, .labelKey:
            let scancode = try reader.readUInt16()
            let isDown = try reader.readBool()
            let modifiers = try KeyModifiers(rawValue: reader.readUInt8())
            let names: KeyName = tag == .key ? .position : .usLabel
            try validateKey(scancode, modifiers: modifiers, names: names)
            return .key(scancode: scancode, isDown: isDown, modifiers: modifiers, names: names)
        case .dictatedText:
            return try .dictatedText(reader.readString(maxBytes: maxDictatedBytes))
        case .systemAction:
            let rawAction = try reader.readUInt8()
            guard let action = SystemAction(rawValue: rawAction) else {
                throw .valueOutOfRange("unknown system action \(rawAction)")
            }
            return .systemAction(action)
        case .contentZoom:
            let rawPhase = try reader.readUInt8()
            guard let phase = ContentZoomPhase(rawValue: rawPhase) else {
                throw .valueOutOfRange("unknown content zoom phase \(rawPhase)")
            }
            let delta = try reader.readFloat()
            return .contentZoom(phase: phase, magnificationDelta: delta)
        case .typedText:
            let deleteCount = try reader.readUInt16()
            let text = try reader.readString(maxBytes: maxDictatedBytes)
            try validateTyped(text, deleting: deleteCount)
            return .typedText(text, deleting: deleteCount)
        }
    }

    private static func validateKey(
        _ scancode: UInt16,
        modifiers: KeyModifiers,
        names: KeyName
    ) throws(ProtocolError) {
        guard names == .usLabel else {
            return
        }
        guard KeyName(drawnKey: scancode) == .usLabel else {
            throw .valueOutOfRange("key \(scancode) has no US label")
        }
        guard modifiers.isSubset(of: .all) else {
            throw .valueOutOfRange("unknown key modifiers \(modifiers.rawValue)")
        }
    }

    private static func validateTyped(_ text: String, deleting deleteCount: UInt16) throws(ProtocolError) {
        guard deleteCount <= maxTypedDeletes else {
            throw .valueOutOfRange("typed text deletes more than \(maxTypedDeletes) characters")
        }
        guard deleteCount > 0 || !text.isEmpty else {
            throw .valueOutOfRange("typed text must have text or a delete count")
        }
    }

    static func validateNormalized(_ value: Float, label: String) throws(ProtocolError) {
        guard value.isFinite, value >= 0, value <= 1 else {
            throw .valueOutOfRange("normalized \(label) must be within 0...1")
        }
    }
}
