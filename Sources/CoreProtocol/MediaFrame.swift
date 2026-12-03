import Foundation

public enum VideoCodec: UInt8, CaseIterable, Equatable, Sendable {
    case h264 = 1
    case hevc = 2
}

public enum AudioCodec: UInt8, CaseIterable, Equatable, Sendable {
    case opus = 1
    case aac = 2
}

public struct VideoFramePacket: Equatable, Sendable {
    public static let maxEncodedBytes = ChannelKind.video.maxPayloadBytes - 40

    public let surfaceRevision: UInt64
    public let sequence: UInt64
    public let timestampUs: UInt64
    public let codec: VideoCodec
    public let isKeyframe: Bool
    public let width: UInt16
    public let height: UInt16
    public let payload: Data

    public init(
        surfaceRevision: UInt64 = 1,
        sequence: UInt64,
        timestampUs: UInt64,
        codec: VideoCodec,
        isKeyframe: Bool,
        width: UInt16,
        height: UInt16,
        payload: Data
    ) throws(ProtocolError) {
        guard surfaceRevision > 0 else {
            throw .valueOutOfRange("surface revision must be positive")
        }
        guard width > 0, height > 0 else {
            throw .valueOutOfRange("video dimensions must be positive")
        }
        guard payload.count <= Self.maxEncodedBytes else {
            throw .payloadTooLarge(channel: .video, maxBytes: Self.maxEncodedBytes, actual: payload.count)
        }
        self.surfaceRevision = surfaceRevision
        self.sequence = sequence
        self.timestampUs = timestampUs
        self.codec = codec
        self.isKeyframe = isKeyframe
        self.width = width
        self.height = height
        self.payload = payload
    }

    public func encode() throws(ProtocolError) -> Data {
        var writer = BinaryWriter(capacity: 34 + payload.count)
        writer.writeUInt64(surfaceRevision)
        writer.writeUInt64(sequence)
        writer.writeUInt64(timestampUs)
        writer.writeUInt8(codec.rawValue)
        writer.writeBool(isKeyframe)
        writer.writeUInt16(width)
        writer.writeUInt16(height)
        try writer.writeLengthPrefixedBytes(payload, maxBytes: Self.maxEncodedBytes)
        return writer.data
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var reader = BinaryReader(data)
        let surfaceRevision = try reader.readUInt64()
        let sequence = try reader.readUInt64()
        let timestampUs = try reader.readUInt64()
        let rawCodec = try reader.readUInt8()
        guard let codec = VideoCodec(rawValue: rawCodec) else {
            throw .valueOutOfRange("unknown video codec \(rawCodec)")
        }
        let isKeyframe = try reader.readBool()
        let width = try reader.readUInt16()
        let height = try reader.readUInt16()
        let payload = try reader.readLengthPrefixedBytes(maxBytes: Self.maxEncodedBytes)
        try reader.ensureEmpty()
        return try Self(
            surfaceRevision: surfaceRevision,
            sequence: sequence,
            timestampUs: timestampUs,
            codec: codec,
            isKeyframe: isKeyframe,
            width: width,
            height: height,
            payload: payload
        )
    }
}

public struct AudioFramePacket: Equatable, Sendable {
    public static let maxEncodedBytes = ChannelKind.audio.maxPayloadBytes - 32

    public let sequence: UInt64
    public let timestampUs: UInt64
    public let codec: AudioCodec
    public let sampleRateHz: UInt32
    public let channelCount: UInt8
    public let payload: Data

    public init(
        sequence: UInt64,
        timestampUs: UInt64,
        codec: AudioCodec,
        sampleRateHz: UInt32,
        channelCount: UInt8,
        payload: Data
    ) throws(ProtocolError) {
        guard sampleRateHz >= 8000, sampleRateHz <= 192_000 else {
            throw .valueOutOfRange("sample rate out of range")
        }
        guard channelCount == 1 || channelCount == 2 else {
            throw .valueOutOfRange("channel count must be 1 or 2")
        }
        guard payload.count <= Self.maxEncodedBytes else {
            throw .payloadTooLarge(channel: .audio, maxBytes: Self.maxEncodedBytes, actual: payload.count)
        }
        self.sequence = sequence
        self.timestampUs = timestampUs
        self.codec = codec
        self.sampleRateHz = sampleRateHz
        self.channelCount = channelCount
        self.payload = payload
    }

    public func encode() throws(ProtocolError) -> Data {
        var writer = BinaryWriter(capacity: 26 + payload.count)
        writer.writeUInt64(sequence)
        writer.writeUInt64(timestampUs)
        writer.writeUInt8(codec.rawValue)
        writer.writeUInt32(sampleRateHz)
        writer.writeUInt8(channelCount)
        try writer.writeLengthPrefixedBytes(payload, maxBytes: Self.maxEncodedBytes)
        return writer.data
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var reader = BinaryReader(data)
        let sequence = try reader.readUInt64()
        let timestampUs = try reader.readUInt64()
        let rawCodec = try reader.readUInt8()
        guard let codec = AudioCodec(rawValue: rawCodec) else {
            throw .valueOutOfRange("unknown audio codec \(rawCodec)")
        }
        let sampleRateHz = try reader.readUInt32()
        let channelCount = try reader.readUInt8()
        let payload = try reader.readLengthPrefixedBytes(maxBytes: Self.maxEncodedBytes)
        try reader.ensureEmpty()
        return try Self(
            sequence: sequence,
            timestampUs: timestampUs,
            codec: codec,
            sampleRateHz: sampleRateHz,
            channelCount: channelCount,
            payload: payload
        )
    }
}
