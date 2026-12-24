import CoreProtocol
import Foundation
import Testing
import TransportCore

@Suite("Media Lane Queues Weighted Scheduling & Bounds")
struct MediaLaneQueuesTests {
    @Test("Weighted service preserves 1:2:1 video:audio:bulk order without evicting keyframes")
    func weightedServiceOrderAndKeyframePreservation() throws {
        var queues = MediaLaneQueues(initialLatch: .needsKeyframe)
        let kf = try WireFrame(channel: .video, payload: Data([1]))
        let delta = try WireFrame(channel: .video, payload: Data([2]))
        let audioFrames = try (0 ..< 4).map { idx in
            try WireFrame(channel: .audio, payload: Data([UInt8(10 + idx)]))
        }
        let bulkFrames = try (0 ..< 2).map { idx in
            try WireFrame(channel: .bulk, payload: Data([UInt8(20 + idx)]))
        }

        #expect(queues.enqueue(delta, isKeyframe: false) == .droppedVideoDelta)
        #expect(queues.enqueue(kf, isKeyframe: true) == .queued)
        #expect(queues.pendingVideoIsKeyframe == true)
        #expect(queues.latch == .keyframeQueued)

        for frame in audioFrames {
            #expect(queues.enqueue(frame, isKeyframe: false) == .queued)
        }
        for frame in bulkFrames {
            #expect(queues.enqueue(frame, isKeyframe: false) == .queued)
        }
        #expect(queues.pendingVideoIsKeyframe == true)

        let cycle = (0 ..< 4).compactMap { _ in queues.dequeue() }
        #expect(cycle.map(\.channel) == [.audio, .video, .audio, .bulk])
        #expect(cycle[0].payload == Data([10]))
        #expect(cycle[1].payload == Data([1]))
        #expect(cycle[2].payload == Data([11]))
        #expect(cycle[3].payload == Data([20]))
        #expect(queues.latch == .streaming)

        let rest = (0 ..< 4).compactMap { _ in queues.dequeue() }
        #expect(rest.map(\.channel) == [.audio, .audio, .bulk])
        #expect(queues.isEmpty)
    }

    @Test("Delta drop while keyframe queued keeps keyframe intact and latches needsKeyframe")
    func deltaDropPreservesQueuedKeyframeAndLatchesGap() throws {
        var queues = MediaLaneQueues()
        let kf1 = try WireFrame(channel: .video, payload: Data([1]))
        let delta = try WireFrame(channel: .video, payload: Data([2]))
        let kf2 = try WireFrame(channel: .video, payload: Data([3]))

        #expect(queues.enqueue(kf1, isKeyframe: true) == .queued)
        #expect(queues.enqueue(delta, isKeyframe: false) == .droppedVideoDelta)
        #expect(queues.pendingVideoIsKeyframe == true)
        #expect(queues.latch == .needsKeyframe)
        #expect(queues.snapshot.droppedVideoFrames == 1)

        let first = queues.dequeue()
        #expect(first?.payload == Data([1]))
        #expect(queues.latch == .needsKeyframe)
        #expect(queues.enqueue(delta, isKeyframe: false) == .droppedVideoDelta)

        #expect(queues.enqueue(kf2, isKeyframe: true) == .queued)
        #expect(queues.latch == .keyframeQueued)
        let second = queues.dequeue()
        #expect(second?.payload == Data([3]))
        #expect(queues.latch == .streaming)
    }

    @Test("Audio ring drops oldest at packet and byte bounds while bulk applies zero-drop backpressure")
    func audioRingAndBulkBounds() throws {
        let limits = MediaLaneLimits(audioPackets: 3, audioBytes: 12, bulkFrames: 2, bulkBytes: 10)
        var queues = MediaLaneQueues(limits: limits)

        #expect(try queues.enqueue(
            WireFrame(channel: .audio, payload: Data(repeating: 1, count: 4)),
            isKeyframe: false
        ) == .queued)
        #expect(try queues.enqueue(
            WireFrame(channel: .audio, payload: Data(repeating: 2, count: 4)),
            isKeyframe: false
        ) == .queued)
        #expect(try queues.enqueue(
            WireFrame(channel: .audio, payload: Data(repeating: 3, count: 4)),
            isKeyframe: false
        ) == .queued)
        #expect(
            try queues.enqueue(WireFrame(channel: .audio, payload: Data(repeating: 4, count: 4)), isKeyframe: false)
                == .droppedOldestAudio(count: 1)
        )
        #expect(
            try queues.enqueue(WireFrame(channel: .audio, payload: Data(repeating: 5, count: 13)), isKeyframe: false)
                == .frameTooLarge
        )
        #expect(queues.snapshot.pendingAudioPackets == 3)
        #expect(queues.snapshot.queuedAudioBytes == 12)

        #expect(try queues
            .enqueue(WireFrame(channel: .bulk, payload: Data(repeating: 7, count: 5)), isKeyframe: false) == .queued)
        #expect(try queues
            .enqueue(WireFrame(channel: .bulk, payload: Data(repeating: 8, count: 5)), isKeyframe: false) == .queued)
        #expect(try queues
            .enqueue(WireFrame(channel: .bulk, payload: Data(repeating: 9, count: 1)), isKeyframe: false) == .bulkFull)
        #expect(try queues.enqueue(
            WireFrame(channel: .bulk, payload: Data(repeating: 9, count: 11)),
            isKeyframe: false
        ) == .frameTooLarge)
        #expect(queues.snapshot.pendingBulkFrames == 2)
        #expect(queues.snapshot.queuedBulkBytes == 10)
        #expect(try queues
            .enqueue(WireFrame(channel: .control, payload: Data([0])), isKeyframe: false) == .notMediaChannel)
    }

    @Test("flushAudio clears queued audio without disturbing pending video or bulk")
    func flushAudioLeavesVideoAndBulkIntact() throws {
        var queues = MediaLaneQueues()
        let kf = try WireFrame(channel: .video, payload: Data([0xAA]))
        let audio = try WireFrame(channel: .audio, payload: Data([0xBB]))
        let bulk = try WireFrame(channel: .bulk, payload: Data([0xCC]))

        _ = queues.enqueue(kf, isKeyframe: true)
        _ = queues.enqueue(audio, isKeyframe: false)
        _ = queues.enqueue(bulk, isKeyframe: false)

        queues.flushAudio()
        #expect(queues.snapshot.pendingAudioPackets == 0)
        #expect(queues.snapshot.queuedAudioBytes == 0)
        #expect(queues.snapshot.droppedAudioPackets == 1)
        #expect(queues.snapshot.pendingVideoFrames == 1)
        #expect(queues.snapshot.pendingBulkFrames == 1)

        #expect(queues.dequeue()?.channel == .video)
        #expect(queues.dequeue()?.channel == .bulk)
        #expect(queues.dequeue() == nil)
    }

    @Test("Bounded FIFO video policy delivers back-to-back keyframe and delta without latching needsKeyframe")
    func boundedFIFOVideoPolicyPreservesKeyframesAndRecoversWithoutPermanentLatch() throws {
        var queues = MediaLaneQueues(videoPolicy: .boundedFIFO(maxFrames: 2))
        let kf1 = try WireFrame(channel: .video, payload: Data([1]))
        let delta2 = try WireFrame(channel: .video, payload: Data([2]))
        let delta3 = try WireFrame(channel: .video, payload: Data([3]))
        let delta4 = try WireFrame(channel: .video, payload: Data([4]))
        let kf5 = try WireFrame(channel: .video, payload: Data([5]))
        let kf6 = try WireFrame(channel: .video, payload: Data([6]))

        #expect(queues.enqueue(kf1, isKeyframe: true) == .queued)
        #expect(queues.enqueue(delta2, isKeyframe: false) == .queued)
        #expect(queues.snapshot.pendingVideoFrames == 2)
        #expect(queues.enqueue(delta3, isKeyframe: false) == .droppedVideoDelta)
        #expect(queues.latch == .streaming)
        #expect(queues.pendingVideoIsKeyframe == true)

        #expect(queues.dequeue()?.payload == Data([1]))
        #expect(queues.enqueue(delta4, isKeyframe: false) == .queued)
        #expect(queues.dequeue()?.payload == Data([2]))
        #expect(queues.dequeue()?.payload == Data([4]))

        #expect(queues.enqueue(kf1, isKeyframe: true) == .queued)
        #expect(queues.enqueue(delta2, isKeyframe: false) == .queued)
        #expect(queues.enqueue(kf5, isKeyframe: true) == .queued)
        #expect(queues.snapshot.pendingVideoFrames == 1)
        #expect(queues.enqueue(kf6, isKeyframe: true) == .queued)
        #expect(queues.dequeue()?.payload == Data([5]))
        #expect(queues.dequeue()?.payload == Data([6]))
        #expect(queues.isEmpty)
    }

    @Test(
        "An ended surface leaves no picture, and the next one stays [control:lane-ended-surface]",
        arguments: [VideoQueuePolicy.singleSlotKeyframeLatch, .boundedFIFO(maxFrames: 2)]
    )
    func endedSurfaceLeavesNoPicture(policy: VideoQueuePolicy) throws {
        var queues = MediaLaneQueues(videoPolicy: policy)
        let old = try picture(sequence: 1, surfaceRevision: 1)
        let next = try picture(sequence: 2, surfaceRevision: 2)
        let audio = try WireFrame(channel: .audio, payload: Data([10]))
        let bulk = try WireFrame(channel: .bulk, payload: Data([20]))
        for frame in [old, audio, bulk] {
            #expect(queues.enqueue(frame, isKeyframe: frame.channel == .video) == .queued)
        }

        queues.endSurface(1)
        let afterTheEnd = queues.snapshot
        #expect(queues.enqueue(next, isKeyframe: true) == .queued)
        queues.endSurface(1)
        let videoLeft = (0 ..< 4).compactMap { _ in queues.dequeue() }.filter { $0.channel == .video }

        #expect(afterTheEnd.pendingVideoFrames == 0)
        #expect(afterTheEnd.videoLatch != .keyframeQueued)
        #expect([afterTheEnd.droppedVideoFrames, afterTheEnd.droppedAudioPackets] == [0, 0])
        #expect(afterTheEnd.pendingAudioPackets == 1)
        #expect(afterTheEnd.pendingBulkFrames == 1)
        #expect(videoLeft == [next])
    }

    @Test("A late end of an older surface opens no closed one [control:lane-ended-surface-order]")
    func lateEndOpensNothing() {
        var queues = MediaLaneQueues()
        queues.endSurface(2)
        queues.endSurface(1)

        #expect([1, 2, 3].map { queues.refuses(surfaceRevision: $0) } == [true, true, false])
    }

    private func picture(sequence: UInt64, surfaceRevision: UInt64) throws -> WireFrame {
        try WireFrame(channel: .video, payload: VideoFramePacket(
            surfaceRevision: surfaceRevision,
            sequence: sequence,
            timestampUs: sequence,
            codec: .hevc,
            isKeyframe: true,
            width: 64,
            height: 64,
            payload: Data([1])
        ).encode())
    }
}
