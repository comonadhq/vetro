import Foundation

public enum TunnelVideoRecovery: Equatable, Sendable {
    case streaming
    case needsKeyframe
    case keyframeOutstanding
}

public struct TunnelCongestionSample: Equatable, Sendable {
    public let controlRTT: Duration?
    public let pendingMediaFrames: Int
    public let oldestUnwrittenMediaAge: Duration?
    public let droppedMediaFrames: UInt64
    public let sentMediaFrames: UInt64
    public let videoRecovery: TunnelVideoRecovery

    public var controlRTTMs: Double? {
        guard let controlRTT else {
            return nil
        }
        return Double(controlRTT.components.seconds) * 1000.0
            + Double(controlRTT.components.attoseconds) / 1_000_000_000_000_000.0
    }

    public init(
        controlRTT: Duration?,
        pendingMediaFrames: Int,
        oldestUnwrittenMediaAge: Duration?,
        droppedMediaFrames: UInt64,
        sentMediaFrames: UInt64,
        videoRecovery: TunnelVideoRecovery
    ) {
        self.controlRTT = controlRTT
        self.pendingMediaFrames = max(0, pendingMediaFrames)
        self.oldestUnwrittenMediaAge = oldestUnwrittenMediaAge
        self.droppedMediaFrames = droppedMediaFrames
        self.sentMediaFrames = sentMediaFrames
        self.videoRecovery = videoRecovery
    }

    public func withControlRTT(_ rtt: Duration?) -> Self {
        Self(
            controlRTT: rtt,
            pendingMediaFrames: pendingMediaFrames,
            oldestUnwrittenMediaAge: oldestUnwrittenMediaAge,
            droppedMediaFrames: droppedMediaFrames,
            sentMediaFrames: sentMediaFrames,
            videoRecovery: videoRecovery
        )
    }
}
