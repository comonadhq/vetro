import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
@Suite("HardwareVideoRenderer Keyframe Request Recovery")
struct HardwareVideoRendererKeyframeTests {
    @Test(
        "Renderer requests one keyframe on initial or revision delta drops [control:renderer-requests-one-keyframe]"
    )
    func requestsSingleKeyframeOnInitialAndRevisionDeltaDrops() throws {
        let encoded = try TestVideoEncoderHelper.encodeStreamPackets(codec: .h264, frameCount: 6)
        let firstKeyframe = encoded.first(where: \.isKeyframe)
        let keyframeTemplate = try #require(firstKeyframe)
        let deltaTemplates = encoded.filter { !$0.isKeyframe }
        try #require(deltaTemplates.count >= 3)

        let sink = SpyVideoDisplaySink()
        var callbackCount = 0
        let renderer = HardwareVideoRenderer(sink: sink) { callbackCount += 1 }

        for offset in 0 ..< 3 {
            let delta = try packet(from: deltaTemplates[offset], sequence: UInt64(offset + 2), surfaceRevision: 1)
            #expect(renderer.decodeFrame(delta) == .droppedAwaitingKeyframe)
        }
        #expect(callbackCount == 1)
        #expect(renderer.keyframeRequestCount == 1)
        #expect(renderer.droppedFramesAwaitingKeyframe == 3)

        let rev1Key = try packet(from: keyframeTemplate, sequence: 10, surfaceRevision: 1)
        #expect(renderer.decodeFrame(rev1Key) == .rendered(sequence: 10, isKeyframe: true))
        #expect(renderer.recoveryState == .streaming)

        let gapDelta1 = try packet(from: deltaTemplates[0], sequence: 12, surfaceRevision: 1)
        let gapDelta2 = try packet(from: deltaTemplates[1], sequence: 13, surfaceRevision: 1)
        #expect(renderer.decodeFrame(gapDelta1) == .droppedAwaitingKeyframe)
        #expect(renderer.recoveryState == .awaitingKeyframe)
        #expect(renderer.decodeFrame(gapDelta2) == .droppedAwaitingKeyframe)
        #expect(callbackCount == 2)
        #expect(renderer.keyframeRequestCount == 2)

        let rev1RecoveryKey = try packet(from: keyframeTemplate, sequence: 14, surfaceRevision: 1)
        #expect(renderer.decodeFrame(rev1RecoveryKey) == .rendered(sequence: 14, isKeyframe: true))
        #expect(renderer.recoveryState == .streaming)

        renderer.applyAuthoritativeSurfaceRevision(2)
        let rev2Delta1 = try packet(from: deltaTemplates[0], sequence: 15, surfaceRevision: 2)
        let rev2Delta2 = try packet(from: deltaTemplates[1], sequence: 16, surfaceRevision: 2)
        #expect(renderer.decodeFrame(rev2Delta1) == .droppedAwaitingKeyframe)
        #expect(renderer.decodeFrame(rev2Delta2) == .droppedAwaitingKeyframe)
        #expect(callbackCount == 3)
        #expect(renderer.keyframeRequestCount == 3)

        renderer.applyAuthoritativeSurfaceRevision(0)
        let unavailableDelta = try packet(from: deltaTemplates[0], sequence: 17, surfaceRevision: 3)
        #expect(renderer.decodeFrame(unavailableDelta) == .droppedAwaitingKeyframe)
        #expect(callbackCount == 3)
        #expect(renderer.keyframeRequestCount == 3)
    }

    @Test(
        "A broken frame on a still Mac screen asks for one new picture [control:client-video-broken-still-frame]"
    )
    func brokenFrameWithNoNextFrameRequestsOneKeyframe() async throws {
        let encoded = try TestVideoEncoderHelper.encodeStreamPackets(codec: .h264, frameCount: 3)
        let sink = AVSampleBufferDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        #expect(renderer.decodeFrame(encoded[0]) == .rendered(sequence: 0, isKeyframe: true))

        var damaged = encoded[1].payload
        for offset in 6 ..< damaged.count {
            damaged[offset] = UInt8(truncatingIfNeeded: offset &* 37)
        }
        let broken = try packet(from: encoded[1], sequence: 1, surfaceRevision: 1, payload: damaged)
        #expect(renderer.decodeFrame(broken) == .rendered(sequence: 1, isKeyframe: false))
        #expect(renderer.keyframeRequestCount == 0)

        let deadline = ContinuousClock.now + .seconds(2)
        while renderer.keyframeRequestCount == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(renderer.keyframeRequestCount == 1)
        #expect(renderer.recoveryState == .recoveringAfterFailure)

        let recovery = try packet(from: encoded[0], sequence: 2, surfaceRevision: 1)
        #expect(renderer.decodeFrame(recovery) == .rendered(sequence: 2, isKeyframe: true))
        try await Task.sleep(for: .milliseconds(50))
        #expect(renderer.recoveryState == .streaming)
        #expect(sink.layerStatus == .rendering)
        #expect(renderer.keyframeRequestCount == 1)
    }

    @Test(
        "A renderer that refuses the requested picture gets it one more time [control:client-video-refused-keyframe]"
    )
    func refusedKeyframeIsShownWithNoSecondRequest() throws {
        let encoded = try TestVideoEncoderHelper.encodeStreamPackets(codec: .h264, frameCount: 2)
        let sink = SpyVideoDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        renderer.handleSceneDidBecomeActive()
        #expect(renderer.keyframeRequestCount == 1)

        sink.refusesNextSample = true
        #expect(renderer.decodeFrame(encoded[0]) == .rendered(sequence: 0, isKeyframe: true))
        #expect(renderer.recoveryState == .streaming)
        #expect(sink.enqueuedSamples.count == 1)
        #expect(sink.flushAndResetCount == 1)
        #expect(renderer.keyframeRequestCount == 1)

        sink.refusesNextSample = true
        #expect(renderer.decodeFrame(encoded[1]) == .droppedAwaitingKeyframe)
        #expect(sink.enqueuedSamples.count == 1)
        #expect(renderer.keyframeRequestCount == 2)
    }

    @Test(
        "The return to the app asks again after a background failure [control:client-video-return-request]"
    )
    func returnToTheAppRequestsAPictureAfterABackgroundFailure() throws {
        let encoded = try TestVideoEncoderHelper.encodeStreamPackets(codec: .h264, frameCount: 1)
        let sink = SpyVideoDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)
        #expect(renderer.decodeFrame(encoded[0]) == .rendered(sequence: 0, isKeyframe: true))

        renderer.handleSceneDidEnterBackground()
        sink.simulateFailure()
        #expect(renderer.keyframeRequestCount == 1)

        renderer.handleSceneDidBecomeActive()
        #expect(renderer.keyframeRequestCount == 2)
    }

    private func packet(
        from template: VideoFramePacket,
        sequence: UInt64,
        surfaceRevision: UInt64,
        payload: Data? = nil
    ) throws -> VideoFramePacket {
        try VideoFramePacket(
            surfaceRevision: surfaceRevision,
            sequence: sequence,
            timestampUs: template.timestampUs,
            codec: template.codec,
            isKeyframe: template.isKeyframe,
            width: template.width,
            height: template.height,
            payload: payload ?? template.payload
        )
    }
}
