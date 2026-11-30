import Foundation

public enum WebSocketLane: Equatable, Sendable {
    case control
    case media
}

public enum ChannelKind: UInt8, CaseIterable, Equatable, Sendable {
    case control = 1
    case input = 2
    case video = 3
    case audio = 4
    case bulk = 5

    public var maxPayloadBytes: Int {
        switch self {
        case .control:
            64 * 1024
        case .input:
            16 * 1024
        case .video:
            4 * 1024 * 1024
        case .audio:
            128 * 1024
        case .bulk:
            1024 * 1024
        }
    }

    public var webSocketLane: WebSocketLane {
        switch self {
        case .control, .input:
            .control
        case .video, .audio, .bulk:
            .media
        }
    }
}
