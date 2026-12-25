import Foundation

public struct PencilSample: Equatable, Sendable {
    public let point: TouchPoint
    public let pressure: UInt16
    public let altitude: UInt16
    public let azimuth: UInt16

    public init(point: TouchPoint, pressure: UInt16, altitude: UInt16, azimuth: UInt16) {
        self.point = point
        self.pressure = pressure
        self.altitude = altitude
        self.azimuth = azimuth
    }

    public init(point: TouchPoint, pressure: Double, altitudeAngle: Double, azimuthAngle: Double) {
        let turn = azimuthAngle.truncatingRemainder(dividingBy: 2 * .pi)
        self.init(
            point: point,
            pressure: Self.steps(of: pressure),
            altitude: Self.steps(of: altitudeAngle / (.pi / 2)),
            azimuth: Self.steps(of: (turn < 0 ? turn + 2 * .pi : turn) / (2 * .pi))
        )
    }

    private static func steps(of share: Double) -> UInt16 {
        guard share.isFinite else {
            return 0
        }
        return UInt16((min(max(share, 0), 1) * Double(UInt16.max)).rounded())
    }
}

public enum PencilInput: Equatable, Sendable {
    public static let maxSamples = 32

    case hover(PencilSample)
    case down([PencilSample])
    case move([PencilSample])
    case up([PencilSample])
    case cancel
    case leave

    private enum Phase: UInt8 {
        case hover = 1
        case down = 2
        case move = 3
        case up = 4
        case cancel = 5
        case leave = 6
    }

    public var samples: [PencilSample] {
        switch self {
        case let .hover(sample): [sample]
        case let .down(samples), let .move(samples), let .up(samples): samples
        case .cancel, .leave: []
        }
    }

    private var phase: Phase {
        switch self {
        case .hover: .hover
        case .down: .down
        case .move: .move
        case .up: .up
        case .cancel: .cancel
        case .leave: .leave
        }
    }

    func encode(into writer: inout BinaryWriter) throws(ProtocolError) {
        try Self.validate(samples.count, in: phase)
        writer.writeUInt8(phase.rawValue)
        writer.writeUInt8(UInt8(samples.count))
        for sample in samples {
            try writer.writeTouchPoint(sample.point)
            writer.writeUInt16(sample.pressure)
            writer.writeUInt16(sample.altitude)
            writer.writeUInt16(sample.azimuth)
        }
    }

    static func decode(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let byte = try reader.readUInt8()
        guard let phase = Phase(rawValue: byte) else {
            throw .valueOutOfRange("unknown Pencil phase \(byte)")
        }
        let count = try Int(reader.readUInt8())
        try validate(count, in: phase)
        var samples: [PencilSample] = []
        samples.reserveCapacity(count)
        for _ in 0 ..< count {
            try samples.append(PencilSample(
                point: reader.readTouchPoint(),
                pressure: reader.readUInt16(),
                altitude: reader.readUInt16(),
                azimuth: reader.readUInt16()
            ))
        }
        return switch phase {
        case .hover: .hover(samples[0])
        case .down: .down(samples)
        case .move: .move(samples)
        case .up: .up(samples)
        case .cancel: .cancel
        case .leave: .leave
        }
    }

    private static func validate(_ count: Int, in phase: Phase) throws(ProtocolError) {
        let isAllowed = switch phase {
        case .hover: count == 1
        case .down, .move, .up: (1 ... maxSamples).contains(count)
        case .cancel, .leave: count == 0
        }
        guard isAllowed else {
            throw .valueOutOfRange("a Pencil message of phase \(phase.rawValue) cannot have \(count) samples")
        }
    }
}
