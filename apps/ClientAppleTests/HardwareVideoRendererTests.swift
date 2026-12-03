import AVFoundation
import CoreGraphics
import CoreMedia
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
final class SpyVideoDisplaySink: VideoSampleDisplaySink {
    var layerStatus: DisplayLayerStatus = .rendering
    var isReadyForDisplay = true
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    private(set) var enqueuedBuffers: [CMSampleBuffer] = []
    private(set) var flushAndResetCount = 0
    private(set) var flushAndRemoveCount = 0

    func enqueue(_ sampleBuffer: CMSampleBuffer) {
        enqueuedBuffers.append(sampleBuffer)
    }

    func flushAndReset() {
        flushAndResetCount += 1
        layerStatus = .unknown
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }

    func flushAndRemoveDisplayedImage() {
        flushAndResetCount += 1
        flushAndRemoveCount += 1
        layerStatus = .unknown
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }

    func markReadyForDisplay() {
        layerStatus = .rendering
        isReadyForDisplay = true
        onReadyForDisplayChanged?(true)
    }

    func simulateFailure() {
        layerStatus = .failed
        isReadyForDisplay = false
        onStatusDidFail?()
    }
}

@MainActor
@Suite("HardwareVideoRenderer and Predicted Cursor", .serialized)
struct HardwareVideoRendererTests {
    @Test(
        "Decodes 60 fps HEVC/H.264 on real sink and updates cursor [control:client-video-render-cursor]",
        arguments: [VideoCodec.hevc, VideoCodec.h264]
    )
    func decodesEncodedFramesAndAdvancesPredictedCursor(codec: VideoCodec) async throws {
        let measuredFrameCount = 60
        let polarityBatchCount = 3
        let polarityBatchSize = 4
        let packets = try makeContinuousAndPolarityStream(
            codec: codec,
            measuredFrameCount: measuredFrameCount,
            polarityBatchCount: polarityBatchCount,
            polarityBatchSize: polarityBatchSize
        )
        let sink = AVSampleBufferDisplaySink()
        var keyframeRequestCount = 0
        let renderer = HardwareVideoRenderer(sink: sink) { keyframeRequestCount += 1 }
        var cursor = PredictedCursorState()

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180)) { window in
            let host = UIHostingController(rootView: VideoDisplaySurfaceView(renderer: renderer, cursorState: cursor))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            try await waitUntil { sink.displayLayer.superlayer != nil }
            let initialCursorFrame = try await waitForCursorFrame(in: window)
            #expect(abs(initialCursorFrame.midX - 160) <= 2)
            #expect(abs(initialCursorFrame.midY - 90) <= 2)

            let (displayedCheckpoints, displayedFPS) = await renderThroughputAndPolarity(
                packets: packets,
                measuredFrameCount: measuredFrameCount,
                polarityBatchSize: polarityBatchSize,
                renderer: renderer,
                sink: sink
            )
            #expect(renderer.recoveryState == .streaming)
            #expect(renderer.renderedFrameCount == packets.count)
            #expect(renderer.activeCodec == codec)
            #expect(renderer.videoSize == CGSize(width: 320, height: 180))
            #expect(sink.layerStatus == .rendering)
            #expect(sink.displayLayer.sampleBufferRenderer.error == nil)
            #expect(keyframeRequestCount == 0)
            #expect(displayedCheckpoints == polarityBatchCount + 2)
            #expect(displayedFPS >= 60.0)

            cursor.setZoomScale(2.0)
            let moved = cursor.applyRelativeDelta(
                dx: 160,
                dy: 90,
                surfaceSize: CGSize(width: 320, height: 180),
                sensitivity: 1.0
            )
            #expect(moved == CGPoint(x: 1.0, y: 1.0))
            #expect(cursor.viewportOffset == CGPoint(x: 0.5, y: 0.5))

            host.rootView = VideoDisplaySurfaceView(renderer: renderer, cursorState: cursor)
            try await waitUntil {
                window.layoutIfNeeded()
                return abs(sink.displayLayer.bounds.width - 640) <= 1 && abs(sink.displayLayer.bounds.height - 360) <= 1
            }
            let movedCursorFrame = try await waitForCursorFrame(in: window)
            #expect(abs(movedCursorFrame.midX - 320) <= 2)
            #expect(abs(movedCursorFrame.midY - 180) <= 2)
        }
    }

    @Test(
        "Failed layer resets decoder and emits 1 requestKeyframe [control:client-video-failed-recovery]"
    )
    func failedLayerResetsDecoderAndRequestsSingleKeyframe() throws {
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        let sink = SpyVideoDisplaySink()
        var keyframeRequestCount = 0
        let renderer = HardwareVideoRenderer(sink: sink) {
            keyframeRequestCount += 1
        }

        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))
        #expect(renderer.decodeFrame(deltaPacket) == .rendered(sequence: 1, isKeyframe: false))

        sink.simulateFailure()
        #expect(sink.flushAndResetCount == 1)
        #expect(renderer.recoveryState == .recoveringAfterFailure)
        #expect(keyframeRequestCount == 1)

        sink.simulateFailure()
        #expect(sink.flushAndResetCount == 2)
        #expect(sink.layerStatus != .failed)
        #expect(keyframeRequestCount == 1)

        renderer.handleSceneDidEnterBackground()
        renderer.handleSceneDidBecomeActive()
        #expect(keyframeRequestCount == 1)

        let droppedDelta = try VideoFramePacket(
            sequence: 2,
            timestampUs: 1_033_333,
            codec: .h264,
            isKeyframe: false,
            width: 320,
            height: 180,
            payload: deltaPacket.payload
        )
        #expect(renderer.decodeFrame(droppedDelta) == .droppedAwaitingKeyframe)
        #expect(renderer.droppedFramesAwaitingKeyframe == 1)
        #expect(sink.enqueuedBuffers.count == 2)
        #expect(keyframeRequestCount == 1)

        sink.layerStatus = .rendering
        let recoveryKey = try VideoFramePacket(
            sequence: 3,
            timestampUs: 1_050_000,
            codec: .h264,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: keyPacket.payload
        )
        #expect(renderer.decodeFrame(recoveryKey) == .rendered(sequence: 3, isKeyframe: true))
        #expect(renderer.recoveryState == .streaming)
        #expect(sink.enqueuedBuffers.count == 3)
        #expect(keyframeRequestCount == 1)

        renderer.handleSceneDidEnterBackground()
        renderer.handleSceneDidBecomeActive()
        #expect(keyframeRequestCount == 2)
    }

    @Test("Sequence gap drops broken delta frame and emits 1 requestKeyframe until fresh IDR")
    func sequenceGapTriggersSingleKeyframeRecovery() throws {
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .hevc)
        let sink = SpyVideoDisplaySink()
        var keyframeRequestCount = 0
        let renderer = HardwareVideoRenderer(sink: sink) {
            keyframeRequestCount += 1
        }

        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))
        let gappedDelta = try VideoFramePacket(
            sequence: 5,
            timestampUs: 1_083_333,
            codec: .hevc,
            isKeyframe: false,
            width: 320,
            height: 180,
            payload: deltaPacket.payload
        )
        #expect(renderer.decodeFrame(gappedDelta) == .droppedAwaitingKeyframe)
        #expect(renderer.recoveryState == .awaitingKeyframe)
        #expect(keyframeRequestCount == 1)

        let nextDelta = try VideoFramePacket(
            sequence: 6,
            timestampUs: 1_100_000,
            codec: .hevc,
            isKeyframe: false,
            width: 320,
            height: 180,
            payload: deltaPacket.payload
        )
        #expect(renderer.decodeFrame(nextDelta) == .droppedAwaitingKeyframe)
        #expect(keyframeRequestCount == 1)

        let freshIDR = try VideoFramePacket(
            sequence: 7,
            timestampUs: 1_116_667,
            codec: .hevc,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: keyPacket.payload
        )
        #expect(renderer.decodeFrame(freshIDR) == .rendered(sequence: 7, isKeyframe: true))
        #expect(renderer.recoveryState == .streaming)
        #expect(keyframeRequestCount == 1)
    }

    @Test("Predicted cursor aligns with aspect-fitted video rect in letterboxed and pillarboxed containers")
    func predictedCursorUsesFittedVideoRect() {
        let letterboxRect = PredictedCursorState.fittedVideoRect(
            videoSize: CGSize(width: 1600, height: 900),
            in: CGSize(width: 390, height: 400)
        )
        #expect(abs(letterboxRect.origin.x - 0) < 0.001)
        #expect(abs(letterboxRect.origin.y - 90.3125) < 0.001)
        #expect(abs(letterboxRect.width - 390) < 0.001)
        #expect(abs(letterboxRect.height - 219.375) < 0.001)

        let pillarboxRect = PredictedCursorState.fittedVideoRect(
            videoSize: CGSize(width: 900, height: 1600),
            in: CGSize(width: 400, height: 400)
        )
        #expect(abs(pillarboxRect.origin.x - 87.5) < 0.001)
        #expect(abs(pillarboxRect.origin.y - 0) < 0.001)
        #expect(abs(pillarboxRect.width - 225) < 0.001)
        #expect(abs(pillarboxRect.height - 400) < 0.001)

        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0, y: 0))
        let topLeft = cursor.cursorPoint(
            in: CGSize(width: 390, height: 400),
            videoSize: CGSize(width: 1600, height: 900)
        )
        #expect(abs(topLeft.x - 0) < 0.001)
        #expect(abs(topLeft.y - 90.3125) < 0.001)

        cursor.applyAbsolutePosition(normalizedX: 1, normalizedY: 1)
        let bottomRight = cursor.cursorPoint(
            in: CGSize(width: 390, height: 400),
            videoSize: CGSize(width: 1600, height: 900)
        )
        #expect(abs(bottomRight.x - 390) < 0.001)
        #expect(abs(bottomRight.y - 309.6875) < 0.001)

        var zoomedCursor = PredictedCursorState(normalizedPosition: CGPoint(x: 1, y: 1), zoomScale: 2.0)
        #expect(zoomedCursor.viewportOffset == CGPoint(x: 0.5, y: 0.5))
        let centerHost = zoomedCursor.normalizedPoint(
            for: CGPoint(x: 195, y: 200),
            in: CGSize(width: 390, height: 400),
            videoSize: CGSize(width: 1600, height: 900)
        )
        #expect(abs(centerHost.x - 0.75) < 0.001)
        #expect(abs(centerHost.y - 0.75) < 0.001)
        zoomedCursor.applyAbsolutePosition(normalizedX: centerHost.x, normalizedY: centerHost.y)
        let roundTrip = zoomedCursor.cursorPoint(
            in: CGSize(width: 390, height: 400),
            videoSize: CGSize(width: 1600, height: 900)
        )
        #expect(abs(roundTrip.x - 195) < 0.001)
        #expect(abs(roundTrip.y - 200) < 0.001)
    }

    @Test("Out-of-range wire timestamp returns VideoDecodeError.invalidTimestamp instead of trapping")
    func outOfRangeTimestampReturnsDecodeError() throws {
        let (keyPacket, _) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        let badTimestampPacket = try VideoFramePacket(
            sequence: 0,
            timestampUs: UInt64.max,
            codec: .h264,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: keyPacket.payload
        )
        let renderer = HardwareVideoRenderer(sink: SpyVideoDisplaySink())
        #expect(renderer.decodeFrame(badTimestampPacket) == .failed(.invalidTimestamp))
    }

    @Test("Revision transition flushes displayed image and waits for sink readiness before advancing revision")
    func revisionChangeFlushesDisplayedImageAndWaitsForReadiness() throws {
        let (rawKey, _) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        let sink = SpyVideoDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)

        let rev1Key = try VideoFramePacket(
            surfaceRevision: 1,
            sequence: 0,
            timestampUs: 1_000_000,
            codec: .h264,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: rawKey.payload
        )
        #expect(renderer.decodeFrame(rev1Key) == .rendered(sequence: 0, isKeyframe: true))
        #expect(renderer.presentedSurfaceRevision == 1)

        renderer.applyAuthoritativeSurfaceRevision(2)
        #expect(sink.flushAndRemoveCount == 1)
        #expect(renderer.presentedSurfaceRevision == nil)

        let rev2Key = try VideoFramePacket(
            surfaceRevision: 2,
            sequence: 0,
            timestampUs: 1_016_667,
            codec: .h264,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: rawKey.payload
        )
        #expect(renderer.decodeFrame(rev2Key) == .rendered(sequence: 0, isKeyframe: true))
        #expect(renderer.presentedSurfaceRevision == nil)

        sink.markReadyForDisplay()
        #expect(renderer.presentedSurfaceRevision == 2)

        let rev3Key = try VideoFramePacket(
            surfaceRevision: 3,
            sequence: 0,
            timestampUs: 1_033_333,
            codec: .h264,
            isKeyframe: true,
            width: 320,
            height: 180,
            payload: rawKey.payload
        )
        #expect(renderer.decodeFrame(rev3Key) == .rendered(sequence: 0, isKeyframe: true))
        #expect(sink.flushAndRemoveCount == 2)
        #expect(renderer.presentedSurfaceRevision == nil)

        sink.markReadyForDisplay()
        #expect(renderer.presentedSurfaceRevision == 3)
    }
}

private extension HardwareVideoRendererTests {
    func makeContinuousAndPolarityStream(
        codec: VideoCodec,
        measuredFrameCount: Int,
        polarityBatchCount: Int,
        polarityBatchSize: Int
    ) throws -> [VideoFramePacket] {
        try TestVideoEncoderHelper.encodeStreamPackets(
            codec: codec,
            frameCount: 1 + measuredFrameCount + polarityBatchCount * polarityBatchSize,
            fillByteForIndex: { index in
                switch index {
                case 0:
                    return 0x20
                case 1 ..< measuredFrameCount:
                    return index.isMultiple(of: 2) ? 0x20 : 0x38
                case measuredFrameCount:
                    return 0xE0
                default:
                    let offset = index - measuredFrameCount - 1
                    let inBatch = offset % polarityBatchSize
                    let targetBright = !(offset / polarityBatchSize).isMultiple(of: 2)
                    if inBatch == polarityBatchSize - 1 {
                        return targetBright ? 0xE0 : 0x20
                    }
                    return targetBright
                        ? (inBatch.isMultiple(of: 2) ? 0x20 : 0x38)
                        : (inBatch.isMultiple(of: 2) ? 0xE0 : 0xC8)
                }
            }
        )
    }

    func enqueuePackets(
        _ packets: ArraySlice<VideoFramePacket>,
        renderer: HardwareVideoRenderer,
        sampleRenderer: AVSampleBufferVideoRenderer
    ) async {
        for packet in packets {
            while !sampleRenderer.isReadyForMoreMediaData {
                await Task.yield()
            }
            #expect(renderer.decodeFrame(packet) == .rendered(sequence: packet.sequence, isKeyframe: packet.isKeyframe))
        }
    }

    func renderThroughputAndPolarity(
        packets: [VideoFramePacket],
        measuredFrameCount: Int,
        polarityBatchSize: Int,
        renderer: HardwareVideoRenderer,
        sink: AVSampleBufferDisplaySink
    ) async -> (displayedCheckpoints: Int, measuredFPS: Double) {
        let sampleRenderer = sink.displayLayer.sampleBufferRenderer
        var checkpoints = 0
        if let keyPacket = packets.first {
            #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: keyPacket.sequence, isKeyframe: true))
            checkpoints += await waitForDisplayedPolarity(on: sampleRenderer, expectBright: false) ? 1 : 0
        }
        let start = ContinuousClock.now
        await enqueuePackets(packets[1 ... measuredFrameCount], renderer: renderer, sampleRenderer: sampleRenderer)
        checkpoints += await waitForDisplayedPolarity(on: sampleRenderer, expectBright: true) ? 1 : 0
        let elapsed = start.duration(to: ContinuousClock.now)
        let elapsedSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        var cursor = measuredFrameCount + 1
        var batchIndex = 0
        while cursor < packets.count {
            let end = min(cursor + polarityBatchSize, packets.count)
            await enqueuePackets(packets[cursor ..< end], renderer: renderer, sampleRenderer: sampleRenderer)
            let expectBright = !batchIndex.isMultiple(of: 2)
            checkpoints += await waitForDisplayedPolarity(on: sampleRenderer, expectBright: expectBright) ? 1 : 0
            cursor = end
            batchIndex += 1
        }
        return (checkpoints, Double(measuredFrameCount) / max(elapsedSeconds, 1e-6))
    }

    func waitForDisplayedPolarity(
        on sampleRenderer: AVSampleBufferVideoRenderer,
        expectBright: Bool,
        timeout: Duration = .seconds(2)
    ) async -> Bool {
        let now = ContinuousClock.now
        let fastPollUntil = now + .milliseconds(8)
        let deadline = now + timeout
        while ContinuousClock.now < deadline {
            if let buffer = sampleRenderer.displayedPixelBuffer(),
               let luma = TestVideoEncoderHelper.sampleCenterLuma(from: buffer) {
                let isBright = luma >= 128
                if isBright == expectBright {
                    return true
                }
            }
            if ContinuousClock.now < fastPollUntil {
                await Task.yield()
            } else {
                try? await Task.sleep(for: .microseconds(200), tolerance: .zero)
            }
        }
        return false
    }

    func waitForCursorFrame(in window: UIWindow) async throws -> CGRect {
        try await waitUntil {
            window.layoutIfNeeded()
            return Self.findCursorView(in: window) != nil
        }
        let cursorView = try #require(Self.findCursorView(in: window))
        return cursorView.convert(cursorView.bounds, to: window)
    }

    static func findCursorView(in root: UIView) -> PredictedCursorIndicatorUIView? {
        if let cursorView = root as? PredictedCursorIndicatorUIView {
            return cursorView
        }
        for subview in root.subviews {
            if let match = findCursorView(in: subview) {
                return match
            }
        }
        return nil
    }

    func waitUntil(timeout: Duration = .seconds(2), condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for VideoDisplaySurfaceView layout")
                throw ProtocolError.invalidState(expected: "condition true", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
