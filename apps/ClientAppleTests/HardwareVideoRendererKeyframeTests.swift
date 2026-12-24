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

    private func packet(
        from template: VideoFramePacket,
        sequence: UInt64,
        surfaceRevision: UInt64
    ) throws -> VideoFramePacket {
        try VideoFramePacket(
            surfaceRevision: surfaceRevision,
            sequence: sequence,
            timestampUs: template.timestampUs,
            codec: template.codec,
            isKeyframe: template.isKeyframe,
            width: template.width,
            height: template.height,
            payload: template.payload
        )
    }
}
