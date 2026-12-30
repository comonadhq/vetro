public struct TextCursorPlace: Equatable, Sendable {
    public let surfaceRevision: UInt64
    public let left: Float
    public let top: Float
    public let right: Float
    public let bottom: Float

    public init(
        surfaceRevision: UInt64,
        left: Float,
        top: Float,
        right: Float,
        bottom: Float
    ) throws(ProtocolError) {
        guard left >= 0, left <= right, right <= 1, top >= 0, top <= bottom, bottom <= 1 else {
            throw .valueOutOfRange("text cursor place")
        }
        self.surfaceRevision = surfaceRevision
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }
}

public struct TextFocus: Equatable, Sendable {
    public let field: UInt32
    public let isOneLine: Bool
    public let hasSelection: Bool
    public let isPassword: Bool
    public let cursor: TextCursorPlace?

    public init(
        field: UInt32,
        isOneLine: Bool,
        hasSelection: Bool = false,
        isPassword: Bool = false,
        cursor: TextCursorPlace?
    ) {
        self.field = field
        self.isOneLine = isOneLine
        self.hasSelection = hasSelection
        self.isPassword = isPassword
        self.cursor = cursor
    }
}
