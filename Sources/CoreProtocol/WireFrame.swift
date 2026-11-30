import Foundation

public struct WireFrame: Equatable, Sendable {
    public static let headerByteCount = 6

    public let channel: ChannelKind
    public let flags: UInt8
    public let payload: Data

    public init(channel: ChannelKind, flags: UInt8 = 0, payload: Data) throws(ProtocolError) {
        guard payload.count <= channel.maxPayloadBytes else {
            throw .payloadTooLarge(channel: channel, maxBytes: channel.maxPayloadBytes, actual: payload.count)
        }
        self.channel = channel
        self.flags = flags
        self.payload = payload
    }

    public func encode() -> Data {
        var writer = BinaryWriter(capacity: Self.headerByteCount + payload.count)
        writer.writeUInt8(channel.rawValue)
        writer.writeUInt8(flags)
        writer.writeUInt32(UInt32(payload.count))
        var result = writer.data
        result.append(payload)
        return result
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var buffer = data
        let frames = try extractFrames(from: &buffer)
        guard frames.count == 1, let first = frames.first else {
            throw .truncatedFrame
        }
        guard buffer.isEmpty else {
            throw .trailingBytes(buffer.count)
        }
        return first
    }

    public static func extractFrames(from buffer: inout Data) throws(ProtocolError) -> [Self] {
        var decoded: [Self] = []
        var offset = buffer.startIndex

        while buffer.distance(from: offset, to: buffer.endIndex) >= Self.headerByteCount {
            let channelByte = buffer[offset]
            guard let channel = ChannelKind(rawValue: channelByte) else {
                throw .unknownChannel(channelByte)
            }
            let flags = buffer[buffer.index(offset, offsetBy: 1)]
            let len0 = UInt32(buffer[buffer.index(offset, offsetBy: 2)]) << 24
            let len1 = UInt32(buffer[buffer.index(offset, offsetBy: 3)]) << 16
            let len2 = UInt32(buffer[buffer.index(offset, offsetBy: 4)]) << 8
            let len3 = UInt32(buffer[buffer.index(offset, offsetBy: 5)])
            let payloadLength = Int(len0 | len1 | len2 | len3)

            guard payloadLength <= channel.maxPayloadBytes else {
                throw .payloadTooLarge(channel: channel, maxBytes: channel.maxPayloadBytes, actual: payloadLength)
            }

            let totalNeeded = Self.headerByteCount + payloadLength
            guard buffer.distance(from: offset, to: buffer.endIndex) >= totalNeeded else {
                break
            }

            let payloadStart = buffer.index(offset, offsetBy: Self.headerByteCount)
            let payloadEnd = buffer.index(payloadStart, offsetBy: payloadLength)
            let payload = Data(buffer[payloadStart ..< payloadEnd])
            try decoded.append(Self(channel: channel, flags: flags, payload: payload))
            offset = payloadEnd
        }

        if offset > buffer.startIndex {
            buffer = Data(buffer[offset...])
        }
        return decoded
    }
}
