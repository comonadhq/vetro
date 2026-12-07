import CoreMedia
import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import VetroClient

@MainActor
private final class TraceTestDisplaySink: VideoSampleDisplaySink {
    var layerStatus: DisplayLayerStatus = .rendering
    var isReadyForDisplay = true
    var failOnNextEnqueue = false
    var dropNextEnqueue = false
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    private(set) var enqueuedCount = 0

    func enqueue(_: CMSampleBuffer) {
        enqueuedCount += 1
        if failOnNextEnqueue {
            failOnNextEnqueue = false
            layerStatus = .failed
            isReadyForDisplay = false
            return
        }
        if dropNextEnqueue {
            dropNextEnqueue = false
            isReadyForDisplay = false
            return
        }
        layerStatus = .rendering
        isReadyForDisplay = true
    }

    func flushAndReset() {
        layerStatus = .unknown
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }

    func flushAndRemoveDisplayedImage() {
        layerStatus = .unknown
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }
}

private final class ManualTraceClock: Sendable {
    private let currentNs: Mutex<UInt64>

    init(startNs: UInt64 = 0) {
        currentNs = Mutex(startNs)
    }

    func now() -> UInt64 {
        currentNs.withLock { $0 }
    }

    func advance(by deltaNs: UInt64) {
        currentNs.withLock { $0 &+= deltaNs }
    }

    func set(_ valueNs: UInt64) {
        currentNs.withLock { $0 = valueNs }
    }
}

@MainActor
@Suite("WalkTrace Recorder and Renderer Integration")
struct WalkTraceTests {
    @Test(
        "300 frames and 20 inputs match fixture p95s and export JSON [control:walk-trace-records-present-and-input]"
    )
    func records300FramesAnd20InputsWithExactP95sAndExport() throws {
        let clock = ManualTraceClock(startNs: 1_000_000_000)
        let trace = WalkTraceRecorder(isEnabled: true, nowNanoseconds: { clock.now() })
        let sink = TraceTestDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)

        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))

        var currentTimeNs: UInt64 = 1_000_000_000
        for frameIndex in 1 ..< 300 {
            let intervalNs = 16_000_000 + UInt64(frameIndex) * 100_000
            let nextFrameTimeNs = currentTimeNs + intervalNs
            if frameIndex <= 20 {
                let inputLeadNs = UInt64(frameIndex) * 1_000_000
                clock.set(nextFrameTimeNs - inputLeadNs)
                trace.recordInputSent()
            }
            clock.set(nextFrameTimeNs)
            let packet = try VideoFramePacket(
                surfaceRevision: 1,
                sequence: UInt64(frameIndex),
                timestampUs: 1_000_000 + UInt64(frameIndex) * 16667,
                codec: .h264,
                isKeyframe: false,
                width: deltaPacket.width,
                height: deltaPacket.height,
                payload: deltaPacket.payload
            )
            #expect(renderer.decodeFrame(packet) == .rendered(sequence: UInt64(frameIndex), isKeyframe: false))
            currentTimeNs = nextFrameTimeNs
        }

        let exportedData = try trace.exportJSONData()
        let exported = try JSONDecoder().decode(WalkTraceExport.self, from: exportedData)

        #expect(exported.framePresentTimesNs.count == 300)
        #expect(exported.inputTimesNs.count == 20)
        #expect(exported.inputToPresentTimesNs.count == 20)
        #expect(exported.summary.frameCount == 300)
        #expect(exported.summary.inputCount == 20)
        #expect(exported.summary.p95FrameIntervalMs == 44.5)
        #expect(exported.summary.p95InputToPresentMs == 19.0)
    }

    @Test("With the walk trace off, the renderer records zero present times and zero inputs")
    func traceOffRecordsZeroSamples() throws {
        let clock = ManualTraceClock(startNs: 5_000_000)
        let trace = WalkTraceRecorder(isEnabled: false, nowNanoseconds: { clock.now() })
        let sink = TraceTestDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)

        trace.recordInputSent()
        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))
        clock.advance(by: 16_000_000)
        #expect(renderer.decodeFrame(deltaPacket) == .rendered(sequence: 1, isKeyframe: false))

        #expect(trace.framePresentTimesNs.isEmpty)
        #expect(trace.inputTimesNs.isEmpty)
        #expect(trace.inputToPresentTimesNs.isEmpty)
        #expect(trace.summary.p95FrameIntervalMs == nil)
        #expect(trace.summary.p95InputToPresentMs == nil)
    }

    @Test("A frame dropped by the display or decoder adds no present time")
    func displayDroppedFramesAddNoPresentTime() throws {
        let clock = ManualTraceClock(startNs: 10_000_000)
        let trace = WalkTraceRecorder(isEnabled: true, nowNanoseconds: { clock.now() })
        let sink = TraceTestDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)

        #expect(renderer.decodeFrame(deltaPacket) == .droppedAwaitingKeyframe)
        #expect(trace.framePresentTimesNs.isEmpty)

        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))
        #expect(trace.framePresentTimesNs == [10_000_000])

        clock.advance(by: 16_000_000)
        sink.dropNextEnqueue = true
        #expect(renderer.decodeFrame(deltaPacket) == .rendered(sequence: 1, isKeyframe: false))
        #expect(trace.framePresentTimesNs == [10_000_000])

        clock.advance(by: 16_000_000)
        let seq2 = try VideoFramePacket(
            surfaceRevision: 1,
            sequence: 2,
            timestampUs: 1_033_333,
            codec: .h264,
            isKeyframe: false,
            width: deltaPacket.width,
            height: deltaPacket.height,
            payload: deltaPacket.payload
        )
        sink.failOnNextEnqueue = true
        #expect(renderer.decodeFrame(seq2) == .droppedAwaitingKeyframe)
        #expect(trace.framePresentTimesNs == [10_000_000])

        clock.advance(by: 16_000_000)
        let recoveryKey = try VideoFramePacket(
            surfaceRevision: 1,
            sequence: 3,
            timestampUs: 1_050_000,
            codec: .h264,
            isKeyframe: true,
            width: keyPacket.width,
            height: keyPacket.height,
            payload: keyPacket.payload
        )
        #expect(renderer.decodeFrame(recoveryKey) == .rendered(sequence: 3, isKeyframe: true))
        #expect(trace.framePresentTimesNs == [10_000_000, 58_000_000])
    }
}
