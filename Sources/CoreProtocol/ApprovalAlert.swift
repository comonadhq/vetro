import Foundation

public struct ApprovalAlert: Equatable, Sendable {
    public static let byteCount = 25
    private static let version: UInt8 = 1
    private static let longestClockDifference: UInt64 = 300

    public let id: UUID
    public let endsAtUnixSeconds: UInt64

    public init(id: UUID, endsAtUnixSeconds: UInt64) {
        self.id = id
        self.endsAtUnixSeconds = endsAtUnixSeconds
    }

    public func isLongOver(atUnixSeconds now: UInt64) -> Bool {
        now > endsAtUnixSeconds && now - endsAtUnixSeconds > Self.longestClockDifference
    }

    public func encode() -> Data {
        var writer = BinaryWriter(capacity: Self.byteCount)
        writer.writeUInt8(Self.version)
        writer.writeUUID(id)
        writer.writeUInt64(endsAtUnixSeconds)
        return writer.data
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var reader = BinaryReader(data)
        guard try reader.readUInt8() == version else {
            throw .valueOutOfRange("unknown alert version")
        }
        let alert = try Self(id: reader.readUUID(), endsAtUnixSeconds: reader.readUInt64())
        try reader.ensureEmpty()
        return alert
    }
}
