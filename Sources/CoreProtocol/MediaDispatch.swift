import Foundation

public enum SessionMediaAction: Equatable, Sendable {
    case acceptVideo(VideoFramePacket)
    case acceptAudio(AudioFramePacket)
    case acceptBulk(BulkFrame)
}

public enum MediaFrameDecoder {
    public static func decode(
        _ frame: WireFrame,
        receiver: SessionRole,
        features: ProtocolFeatureSet? = nil
    ) throws(ProtocolError) -> SessionMediaAction {
        if frame.channel == .audio, receiver == .host, features?.contains(.microphone) == true {
            return try .acceptAudio(AudioFramePacket.decode(frame.payload))
        }
        return switch (frame.channel, receiver) {
        case (.video, .client):
            try .acceptVideo(VideoFramePacket.decode(frame.payload))
        case (.audio, .client):
            try .acceptAudio(AudioFramePacket.decode(frame.payload))
        case (.bulk, _):
            try .acceptBulk(decodeBulk(frame, receiver: receiver))
        case (.video, .host), (.audio, .host):
            throw .invalidState(expected: "media sent by its owning role", actual: "\(frame.channel)")
        case (.control, _), (.input, _):
            throw .invalidState(expected: "media channel", actual: "\(frame.channel)")
        }
    }

    private static func decodeBulk(_ frame: WireFrame, receiver: SessionRole) throws(ProtocolError) -> BulkFrame {
        let bulk = try BulkFrame.decode(frame.payload)
        switch (bulk, receiver) {
        case (.offer, .client):
            throw .invalidState(expected: "clipboard image", actual: "file offer")
        case let (.imageOffer(offer), _) where (offer.copy == nil) != (receiver == .host):
            throw .invalidState(expected: "clipboard image of the sender", actual: "wrong origin")
        default:
            return bulk
        }
    }
}
