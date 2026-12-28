import Foundation

public struct TouchPoint: Equatable, Sendable {
    public let x: Float
    public let y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

public struct SimulatorFingers: Equatable, Sendable {
    public let first: TouchPoint
    public let second: TouchPoint

    public init(first: TouchPoint, second: TouchPoint) {
        self.first = first
        self.second = second
    }
}

public enum DeviceInput: Equatable, Sendable {
    case simulatorFingers(SimulatorFingers?)
    case pencil(PencilInput)
    case gameMouse(GameMouse)
    case gamepad(GamepadState)

    enum Tag: UInt8 {
        case simulatorFingers = 21
        case pencil = 22
        case gameMouse = 23
        case gamepad = 24
    }

    var feature: ProtocolFeatureSet {
        switch self {
        case .simulatorFingers: .simulatorFingers
        case .pencil: .pencil
        case .gameMouse: .gamepad
        case .gamepad: [.gamepad, .directGamepad]
        }
    }

    func encode(into writer: inout BinaryWriter) throws(ProtocolError) {
        switch self {
        case let .simulatorFingers(fingers):
            writer.writeUInt8(Tag.simulatorFingers.rawValue)
            writer.writeBool(fingers != nil)
            for point in fingers.map({ [$0.first, $0.second] }) ?? [] {
                try writer.writeTouchPoint(point)
            }
        case let .pencil(input):
            writer.writeUInt8(Tag.pencil.rawValue)
            try input.encode(into: &writer)
        case let .gameMouse(mouse):
            writer.writeUInt8(Tag.gameMouse.rawValue)
            mouse.encode(into: &writer)
        case let .gamepad(state):
            writer.writeUInt8(Tag.gamepad.rawValue)
            try state.encode(into: &writer)
        }
    }

    static func decode(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self {
        switch tag {
        case .simulatorFingers:
            guard try reader.readBool() else {
                return .simulatorFingers(nil)
            }
            let first = try reader.readTouchPoint()
            return try .simulatorFingers(SimulatorFingers(first: first, second: reader.readTouchPoint()))
        case .pencil:
            return try .pencil(PencilInput.decode(&reader))
        case .gameMouse:
            return try .gameMouse(GameMouse.decode(&reader))
        case .gamepad:
            return try .gamepad(GamepadState.decode(&reader))
        }
    }
}

extension BinaryWriter {
    mutating func writeTouchPoint(_ point: TouchPoint) throws(ProtocolError) {
        try InputEvent.validateNormalized(point.x, label: "x")
        try InputEvent.validateNormalized(point.y, label: "y")
        writeFloat(point.x)
        writeFloat(point.y)
    }
}

extension BinaryReader {
    mutating func readTouchPoint() throws(ProtocolError) -> TouchPoint {
        let point = try TouchPoint(x: readFloat(), y: readFloat())
        try InputEvent.validateNormalized(point.x, label: "x")
        try InputEvent.validateNormalized(point.y, label: "y")
        return point
    }
}
