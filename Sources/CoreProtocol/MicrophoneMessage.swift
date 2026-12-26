import Foundation

public struct MicrophoneListener: Hashable, Sendable {
    public static let maxNameBytes = 96
    public static let others = Self(id: 0, name: nil)

    public let id: UInt32
    public let name: String?

    public init(id: UInt32, name: String?) {
        var kept = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while kept.utf8.count > Self.maxNameBytes {
            kept.removeLast()
        }
        self.id = id
        self.name = kept.isEmpty ? nil : kept
    }
}

public struct MicrophoneListeners: Equatable, Sendable {
    public static let maxCount = 8
    public static let none = Self(revision: 0, all: [])

    public let revision: UInt32
    public let endsConsent: Bool
    public let all: [MicrophoneListener]

    public init(revision: UInt32, endsConsent: Bool = false, all: [MicrophoneListener]) {
        self.revision = revision
        self.endsConsent = endsConsent
        self.all = all.count > Self.maxCount ? all.prefix(Self.maxCount - 1) + [.others] : all
    }

    func encode(into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt32(revision)
        writer.writeBool(endsConsent)
        writer.writeUInt8(UInt8(all.count))
        for listener in all {
            writer.writeUInt32(listener.id)
            try writer.writeString(listener.name ?? "", maxBytes: MicrophoneListener.maxNameBytes)
        }
    }

    static func decode(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let revision = try reader.readUInt32()
        let endsConsent = try reader.readBool()
        let count = try Int(reader.readUInt8())
        guard count <= maxCount else {
            throw .valueOutOfRange("a list of \(count) microphone listeners")
        }
        var all: [MicrophoneListener] = []
        for _ in 0 ..< count {
            try all.append(MicrophoneListener(
                id: reader.readUInt32(),
                name: reader.readString(maxBytes: MicrophoneListener.maxNameBytes)
            ))
        }
        return Self(revision: revision, endsConsent: endsConsent, all: all)
    }
}

public extension AudioFramePacket {
    static let voiceSampleRateHz: UInt32 = 48000

    static func voice(sequence: UInt64, timestampUs: UInt64, payload: Data) throws(ProtocolError) -> Self {
        try Self(
            sequence: sequence,
            timestampUs: timestampUs,
            codec: .opus,
            sampleRateHz: voiceSampleRateHz,
            channelCount: 1,
            payload: payload
        )
    }

    var isVoice: Bool {
        codec == .opus && sampleRateHz == Self.voiceSampleRateHz && channelCount == 1 && !payload.isEmpty
    }
}
