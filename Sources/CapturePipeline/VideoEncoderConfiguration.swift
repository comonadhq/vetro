import CoreProtocol
import Foundation

public struct VideoEncoderConfiguration: Equatable, Sendable {
    public static let minDimension = 16
    public static let maxDimension = Int(UInt16.max)
    public static let minFPS = 1
    public static let maxFPS = 240
    public static let minBitrateBps = 100_000

    public let codec: VideoCodec
    public let width: Int
    public let height: Int
    public let targetBitrateBps: Int
    public let targetFPS: Int
    public let maxKeyFrameIntervalSeconds: Double
    public let allowFrameReordering: Bool
    public private(set) var showsCursor = true
    public private(set) var hiddenProcessID: Int32?

    public init(
        codec: VideoCodec = .hevc,
        width: Int,
        height: Int,
        targetBitrateBps: Int = 12_000_000,
        targetFPS: Int = 60,
        maxKeyFrameIntervalSeconds: Double = 2.0
    ) throws(CaptureError) {
        guard width >= Self.minDimension,
              height >= Self.minDimension,
              width <= Self.maxDimension,
              height <= Self.maxDimension
        else {
            throw .invalidDimensions(width: width, height: height)
        }
        guard targetFPS >= Self.minFPS, targetFPS <= Self.maxFPS else {
            throw .invalidFrameRate(targetFPS)
        }
        guard targetBitrateBps >= Self.minBitrateBps else {
            throw .invalidBitrate(targetBitrateBps)
        }
        self.codec = codec
        self.width = width
        self.height = height
        self.targetBitrateBps = targetBitrateBps
        self.targetFPS = targetFPS
        self.maxKeyFrameIntervalSeconds = max(0.5, maxKeyFrameIntervalSeconds)
        allowFrameReordering = false
    }

    func showingCursor(_ isShown: Bool) -> Self {
        var next = self
        next.showsCursor = isShown
        return next
    }

    func hiding(_ processID: Int32?) -> Self {
        var next = self
        next.hiddenProcessID = processID
        return next
    }
}
