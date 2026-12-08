import Foundation

public enum SessionMediaAction: Equatable, Sendable {
    case acceptVideo(VideoFramePacket)
    case acceptAudio(AudioFramePacket)
    case acceptBulk(BulkFrame)
}

public enum MediaFrameDecoder {
    public static func decode(_ frame: WireFrame, receiver: SessionRole) throws(ProtocolError) -> SessionMediaAction {
        switch (frame.channel, receiver) {
        case (.video, .client):
            try .acceptVideo(VideoFramePacket.decode(frame.payload))
        case (.audio, .client):
            try .acceptAudio(AudioFramePacket.decode(frame.payload))
        case (.bulk, .host):
            try .acceptBulk(BulkFrame.decode(frame.payload))
        case (.video, .host), (.audio, .host), (.bulk, .client):
            throw .invalidState(expected: "media sent by its owning role", actual: "\(frame.channel)")
        case (.control, _), (.input, _):
            throw .invalidState(expected: "media channel", actual: "\(frame.channel)")
        }
    }
}
