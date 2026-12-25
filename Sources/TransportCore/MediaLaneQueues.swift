import CoreProtocol
import Foundation

public enum VideoLatch: Equatable, Sendable {
    case streaming
    case keyframeQueued
    case needsKeyframe
}

public enum VideoQueuePolicy: Equatable, Sendable {
    case singleSlotKeyframeLatch
    case boundedFIFO(maxFrames: Int)
}

public enum MediaEnqueueOutcome: Equatable, Sendable {
    case queued
    case droppedVideoDelta
    case droppedOldestAudio(count: Int)
    case bulkFull
    case frameTooLarge
    case notMediaChannel
}

public struct MediaLaneLimits: Equatable, Sendable {
    public static let standard = Self(audioPackets: 6, audioBytes: 48 * 1024, bulkFrames: 8, bulkBytes: 128 * 1024)

    public let audioPackets: Int
    public let audioBytes: Int
    public let bulkFrames: Int
    public let bulkBytes: Int

    public init(audioPackets: Int, audioBytes: Int, bulkFrames: Int, bulkBytes: Int) {
        self.audioPackets = max(1, audioPackets)
        self.audioBytes = max(1, audioBytes)
        self.bulkFrames = max(1, bulkFrames)
        self.bulkBytes = max(1, bulkBytes)
    }
}

public struct MediaLaneSnapshot: Equatable, Sendable {
    public let pendingVideoFrames: Int
    public let pendingAudioPackets: Int
    public let pendingBulkFrames: Int
    public let droppedVideoFrames: UInt64
    public let droppedAudioPackets: UInt64
    public let queuedAudioBytes: Int
    public let queuedBulkBytes: Int
    public let videoLatch: VideoLatch

    public var totalPendingFrames: Int {
        pendingVideoFrames + pendingAudioPackets + pendingBulkFrames
    }

    public var totalDroppedFrames: UInt64 {
        droppedVideoFrames &+ droppedAudioPackets
    }
}

/// Plaintext media queues for one direction of one media cipher.
/// Callers encrypt each frame from `dequeue()` immediately before the write, in dequeue order.
public struct MediaLaneQueues: Equatable, Sendable {
    private enum Lane: Equatable {
        case video
        case audio
        case bulk
    }

    private struct PendingVideo: Equatable {
        let frame: WireFrame
        let isKeyframe: Bool
        let gapEpoch: UInt64
    }

    private static let serviceOrder: [Lane] = [.audio, .video, .audio, .bulk]

    public let limits: MediaLaneLimits
    public let videoPolicy: VideoQueuePolicy
    private var video: [PendingVideo] = []
    private var audio: [WireFrame] = []
    private var audioBytes = 0
    private var bulk: [WireFrame] = []
    private var bulkBytes = 0
    private var cursor = 0
    private var gapEpoch: UInt64 = 0
    private var droppedVideo: UInt64 = 0
    private var droppedAudio: UInt64 = 0
    private var lastEndedSurface: UInt64 = 0
    public private(set) var latch: VideoLatch

    public init(
        limits: MediaLaneLimits = .standard,
        initialLatch: VideoLatch = .streaming,
        videoPolicy: VideoQueuePolicy = .singleSlotKeyframeLatch
    ) {
        self.limits = limits
        self.videoPolicy = videoPolicy
        latch = initialLatch
    }

    public var isEmpty: Bool {
        video.isEmpty && audio.isEmpty && bulk.isEmpty
    }

    public var pendingVideoIsKeyframe: Bool {
        video.contains { $0.isKeyframe }
    }

    public var snapshot: MediaLaneSnapshot {
        MediaLaneSnapshot(
            pendingVideoFrames: video.count,
            pendingAudioPackets: audio.count,
            pendingBulkFrames: bulk.count,
            droppedVideoFrames: droppedVideo,
            droppedAudioPackets: droppedAudio,
            queuedAudioBytes: audioBytes,
            queuedBulkBytes: bulkBytes,
            videoLatch: latch
        )
    }

    public mutating func enqueue(_ frame: WireFrame, isKeyframe: Bool) -> MediaEnqueueOutcome {
        switch frame.channel {
        case .video:
            enqueueVideo(frame, isKeyframe: isKeyframe)
        case .audio:
            enqueueAudio(frame)
        case .bulk:
            enqueueBulk(frame)
        case .control, .input:
            .notMediaChannel
        }
    }

    public mutating func dequeue() -> WireFrame? {
        for step in 0 ..< Self.serviceOrder.count {
            let index = (cursor + step) % Self.serviceOrder.count
            if let frame = take(Self.serviceOrder[index]) {
                cursor = (index + 1) % Self.serviceOrder.count
                return frame
            }
        }
        return nil
    }

    public mutating func flushAudio() {
        droppedAudio &+= UInt64(audio.count)
        audio.removeAll()
        audioBytes = 0
    }

    public func refuses(surfaceRevision: UInt64) -> Bool {
        surfaceRevision <= lastEndedSurface
    }

    public mutating func endSurface(_ revision: UInt64) {
        lastEndedSurface = max(lastEndedSurface, revision)
        video = video.filter { pending in
            guard let packet = try? VideoFramePacket.decode(pending.frame.payload) else {
                return false
            }
            return !refuses(surfaceRevision: packet.surfaceRevision)
        }
        if video.isEmpty, latch == .keyframeQueued {
            latch = .needsKeyframe
        }
    }

    public mutating func removeAll() {
        video.removeAll()
        audio.removeAll()
        audioBytes = 0
        bulk.removeAll()
        bulkBytes = 0
    }

    private mutating func enqueueVideo(_ frame: WireFrame, isKeyframe: Bool) -> MediaEnqueueOutcome {
        switch videoPolicy {
        case .singleSlotKeyframeLatch:
            enqueueVideoSingleSlot(frame, isKeyframe: isKeyframe)
        case let .boundedFIFO(maxFrames):
            enqueueVideoBoundedFIFO(frame, isKeyframe: isKeyframe, maxFrames: maxFrames)
        }
    }

    private mutating func enqueueVideoSingleSlot(_ frame: WireFrame, isKeyframe: Bool) -> MediaEnqueueOutcome {
        if isKeyframe {
            if !video.isEmpty {
                droppedVideo &+= UInt64(video.count)
            }
            video = [PendingVideo(frame: frame, isKeyframe: true, gapEpoch: gapEpoch)]
            latch = .keyframeQueued
            return .queued
        }
        switch (latch, video.first) {
        case (.streaming, nil):
            video = [PendingVideo(frame: frame, isKeyframe: false, gapEpoch: gapEpoch)]
            return .queued
        case (.streaming, .some):
            video.removeAll()
            droppedVideo &+= 2
            return markGap()
        case (.keyframeQueued, _):
            droppedVideo &+= 1
            return markGap()
        case (.needsKeyframe, _):
            droppedVideo &+= 1
            return .droppedVideoDelta
        }
    }

    private mutating func enqueueVideoBoundedFIFO(
        _ frame: WireFrame,
        isKeyframe: Bool,
        maxFrames: Int
    ) -> MediaEnqueueOutcome {
        let cap = max(1, maxFrames)
        if video.count < cap {
            video.append(PendingVideo(frame: frame, isKeyframe: isKeyframe, gapEpoch: gapEpoch))
            return .queued
        }
        if isKeyframe {
            video.removeFirst()
            droppedVideo &+= 1
            while let head = video.first, !head.isKeyframe {
                video.removeFirst()
                droppedVideo &+= 1
            }
            video.append(PendingVideo(frame: frame, isKeyframe: true, gapEpoch: gapEpoch))
            return .queued
        }
        droppedVideo &+= 1
        return .droppedVideoDelta
    }

    private mutating func markGap() -> MediaEnqueueOutcome {
        gapEpoch &+= 1
        latch = .needsKeyframe
        return .droppedVideoDelta
    }

    private mutating func enqueueAudio(_ frame: WireFrame) -> MediaEnqueueOutcome {
        guard frame.payload.count <= limits.audioBytes else {
            droppedAudio &+= 1
            return .frameTooLarge
        }
        audio.append(frame)
        audioBytes += frame.payload.count
        var dropped = 0
        while audio.count > limits.audioPackets || audioBytes > limits.audioBytes {
            audioBytes -= audio.removeFirst().payload.count
            dropped += 1
        }
        droppedAudio &+= UInt64(dropped)
        return dropped == 0 ? .queued : .droppedOldestAudio(count: dropped)
    }

    private mutating func enqueueBulk(_ frame: WireFrame) -> MediaEnqueueOutcome {
        guard frame.payload.count <= limits.bulkBytes else {
            return .frameTooLarge
        }
        guard bulk.count < limits.bulkFrames, bulkBytes + frame.payload.count <= limits.bulkBytes else {
            return .bulkFull
        }
        bulk.append(frame)
        bulkBytes += frame.payload.count
        return .queued
    }

    private mutating func take(_ lane: Lane) -> WireFrame? {
        switch lane {
        case .video:
            guard !video.isEmpty else {
                return nil
            }
            let pending = video.removeFirst()
            if case .singleSlotKeyframeLatch = videoPolicy, pending.isKeyframe {
                latch = pending.gapEpoch == gapEpoch ? .streaming : .needsKeyframe
            }
            return pending.frame
        case .audio:
            guard !audio.isEmpty else {
                return nil
            }
            let frame = audio.removeFirst()
            audioBytes -= frame.payload.count
            return frame
        case .bulk:
            guard !bulk.isEmpty else {
                return nil
            }
            let frame = bulk.removeFirst()
            bulkBytes -= frame.payload.count
            return frame
        }
    }
}
