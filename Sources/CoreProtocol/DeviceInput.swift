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

    enum Tag: UInt8 {
        case simulatorFingers = 21
    }

    var feature: ProtocolFeatureSet {
        switch self {
        case .simulatorFingers: .simulatorFingers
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
        }
    }
}

private extension BinaryWriter {
    mutating func writeTouchPoint(_ point: TouchPoint) throws(ProtocolError) {
        try InputEvent.validateNormalized(point.x, label: "x")
        try InputEvent.validateNormalized(point.y, label: "y")
        writeFloat(point.x)
        writeFloat(point.y)
    }
}

private extension BinaryReader {
    mutating func readTouchPoint() throws(ProtocolError) -> TouchPoint {
        let point = try TouchPoint(x: readFloat(), y: readFloat())
        try InputEvent.validateNormalized(point.x, label: "x")
        try InputEvent.validateNormalized(point.y, label: "y")
        return point
    }
}
