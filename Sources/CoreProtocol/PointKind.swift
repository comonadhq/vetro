public enum PointKind: UInt8, CaseIterable, Equatable, Sendable {
    case unknown = 0
    case page = 1
    case text = 2
    case selected = 3
    case handle = 4
    case movable = 5
}

public struct PointQuestion: Equatable, Sendable {
    public let number: UInt32
    public let surfaceRevision: UInt64
    public let normalizedX: Float
    public let normalizedY: Float

    public init(
        number: UInt32,
        surfaceRevision: UInt64,
        normalizedX: Float,
        normalizedY: Float
    ) throws(ProtocolError) {
        guard number > 0 else {
            throw .valueOutOfRange("point question number must be greater than zero")
        }
        guard surfaceRevision > 0 else {
            throw .valueOutOfRange("point question surface must be greater than zero")
        }
        guard (0 ... 1).contains(normalizedX), (0 ... 1).contains(normalizedY) else {
            throw .valueOutOfRange("point question coordinate is outside 0...1")
        }
        self.number = number
        self.surfaceRevision = surfaceRevision
        self.normalizedX = normalizedX
        self.normalizedY = normalizedY
    }
}
