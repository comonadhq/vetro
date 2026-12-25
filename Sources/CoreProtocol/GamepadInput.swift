import Foundation

public struct GamepadButtons: OptionSet, Hashable, Sendable {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let a = Self(rawValue: 1 << 0)
    public static let b = Self(rawValue: 1 << 1)
    public static let x = Self(rawValue: 1 << 2)
    public static let y = Self(rawValue: 1 << 3)
    public static let leftShoulder = Self(rawValue: 1 << 4)
    public static let rightShoulder = Self(rawValue: 1 << 5)
    public static let leftStick = Self(rawValue: 1 << 6)
    public static let rightStick = Self(rawValue: 1 << 7)
    public static let menu = Self(rawValue: 1 << 8)
    public static let options = Self(rawValue: 1 << 9)
    public static let up = Self(rawValue: 1 << 10)
    public static let down = Self(rawValue: 1 << 11)
    public static let left = Self(rawValue: 1 << 12)
    public static let right = Self(rawValue: 1 << 13)

    static let known = Self(rawValue: 0x3FFF)
}

public struct GamepadStick: Equatable, Sendable {
    public static let center = Self(x: 0, y: 0)
    private static let steps = 32767.0

    public let x: Int16
    public let y: Int16

    public init(x: Int16, y: Int16) {
        self.x = max(x, -.max)
        self.y = max(y, -.max)
    }

    public init(right: Double, up: Double) {
        self.init(x: Self.steps(of: right), y: Self.steps(of: up))
    }

    public var right: Double {
        Double(x) / Self.steps
    }

    public var up: Double {
        Double(y) / Self.steps
    }

    private static func steps(of share: Double) -> Int16 {
        share.isFinite ? Int16((min(max(share, -1), 1) * steps).rounded()) : 0
    }
}

public struct GamepadState: Equatable, Sendable {
    public static let neutral = Self()

    public var leftStick: GamepadStick
    public var rightStick: GamepadStick
    public var leftTrigger: UInt8
    public var rightTrigger: UInt8
    public var buttons: GamepadButtons

    public init(
        leftStick: GamepadStick = .center,
        rightStick: GamepadStick = .center,
        leftTrigger: UInt8 = 0,
        rightTrigger: UInt8 = 0,
        buttons: GamepadButtons = []
    ) {
        self.leftStick = leftStick
        self.rightStick = rightStick
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
        self.buttons = buttons
    }

    func encode(into writer: inout BinaryWriter) throws(ProtocolError) {
        guard buttons.isSubset(of: .known) else {
            throw .valueOutOfRange("unknown gamepad button")
        }
        for axis in [leftStick.x, leftStick.y, rightStick.x, rightStick.y] {
            writer.writeUInt16(UInt16(bitPattern: axis))
        }
        writer.writeUInt8(leftTrigger)
        writer.writeUInt8(rightTrigger)
        writer.writeUInt16(buttons.rawValue)
    }

    static func decode(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let state = try Self(
            leftStick: reader.readGamepadStick(),
            rightStick: reader.readGamepadStick(),
            leftTrigger: reader.readUInt8(),
            rightTrigger: reader.readUInt8(),
            buttons: GamepadButtons(rawValue: reader.readUInt16())
        )
        guard state.buttons.isSubset(of: .known) else {
            throw .valueOutOfRange("unknown gamepad button")
        }
        return state
    }
}

public enum GameMouse: Equatable, Sendable {
    case turn(deltaX: Int16, deltaY: Int16)
    case button(MouseButton, isDown: Bool)

    private enum Kind: UInt8 {
        case turn = 1
        case button = 2
    }

    func encode(into writer: inout BinaryWriter) {
        switch self {
        case let .turn(deltaX, deltaY):
            writer.writeUInt8(Kind.turn.rawValue)
            writer.writeUInt16(UInt16(bitPattern: deltaX))
            writer.writeUInt16(UInt16(bitPattern: deltaY))
        case let .button(button, isDown):
            writer.writeUInt8(Kind.button.rawValue)
            writer.writeUInt8(button.rawValue)
            writer.writeBool(isDown)
        }
    }

    static func decode(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let byte = try reader.readUInt8()
        switch Kind(rawValue: byte) {
        case .turn:
            return try .turn(
                deltaX: Int16(bitPattern: reader.readUInt16()),
                deltaY: Int16(bitPattern: reader.readUInt16())
            )
        case .button:
            let rawButton = try reader.readUInt8()
            guard let button = MouseButton(rawValue: rawButton) else {
                throw .valueOutOfRange("unknown mouse button \(rawButton)")
            }
            return try .button(button, isDown: reader.readBool())
        case nil:
            throw .valueOutOfRange("unknown game mouse message \(byte)")
        }
    }
}

private extension BinaryReader {
    mutating func readGamepadStick() throws(ProtocolError) -> GamepadStick {
        let x = try Int16(bitPattern: readUInt16())
        let y = try Int16(bitPattern: readUInt16())
        guard x > .min, y > .min else {
            throw .valueOutOfRange("a gamepad stick must be within -32767...32767")
        }
        return GamepadStick(x: x, y: y)
    }
}
