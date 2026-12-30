#if os(macOS)
    import CapturePipeline
    import CoreGraphics
    import CoreProtocol
    import CoreVideo
    import Foundation
    import RateControl
    import Synchronization
    import Testing

    @Suite("Display frame freshness fence and pipeline latency tracking", .timeLimit(.minutes(1)))
    struct DisplayFrameFenceAndLatencyTests {
        @Test("DisplayFrameFence advance is monotonic, idempotent, and strictly gates frame timestamps")
        func fenceMonotonicityAndIdempotenceLaws() {
            let values: [UInt64] = [0, 1, 50, 100, UInt64.max - 1, UInt64.max]
            for a in values {
                var fa = DisplayFrameFence(requiredAfterTimestampUs: a)
                fa.advance(to: a)
                #expect(fa.requiredAfterTimestampUs == a)
                if a == 0 {
                    #expect(fa.isSatisfied(by: 0))
                    #expect(fa.isSatisfied(by: 1))
                } else {
                    #expect(!fa.isSatisfied(by: a))
                    #expect(!fa.isSatisfied(by: a - 1))
                    if a < UInt64.max {
                        #expect(fa.isSatisfied(by: a + 1))
                    }
                }
                for b in values {
                    var ab = DisplayFrameFence.open
                    ab.advance(to: a)
                    ab.advance(to: b)
                    var ba = DisplayFrameFence.open
                    ba.advance(to: b)
                    ba.advance(to: a)
                    #expect(ab == ba)
                    #expect(ab.requiredAfterTimestampUs == max(a, b))
                }
            }
        }

        @Test("Coordinator records per-stage latency, zeroes still-frame keyframe queue delay, and resets on start")
        func coordinatorRecordsPerStageLatency() async throws {
            let display = DisplayDescriptor(id: 9, name: "Main", width: 320, height: 180, scaleFactor: 1)
            let source = FenceStubCaptureSource(displays: [display])
            let clock = StepClock([
                1_000_000, 3_000_000, 8_000_000, 10_000_000,
                20_000_000, 21_000_000, 24_000_000, 25_000_000,
                10_025_000_000, 10_027_000_000, 10_028_000_000
            ])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in FenceStubEncoder() },
                monotonicClockNs: { clock.next() }
            )
            let owner = UUID()
            let sentCount = Mutex(0)
            _ = try await coordinator.start(
                ownerID: owner,
                displayID: 9,
                codec: .hevc,
                profile: .localNetwork
            ) { _ in
                sentCount.withLock { $0 += 1 }
            }

            let frameA = try makeBuffer(width: 320, height: 180, fill: 0x20)
            await source.emit(frameA, timestampUs: 100)
            try await waitUntil { sentCount.withLock { $0 } == 1 }

            let frameB = try makeBuffer(width: 320, height: 180, fill: 0x40)
            await source.emit(frameB, timestampUs: 200)
            try await waitUntil { sentCount.withLock { $0 } == 2 }

            let snap = await coordinator.pipelineLatencySnapshot
            #expect(snap.totalRecordedFrames == 2)
            #expect(snap.windowSampleCount == 2)
            #expect(snap.queueDelay == StageLatencyStats(p50Ms: 1.0, p95Ms: 2.0, maxMs: 2.0))
            #expect(snap.encodeDuration == StageLatencyStats(p50Ms: 3.0, p95Ms: 5.0, maxMs: 5.0))
            #expect(snap.sendDuration == StageLatencyStats(p50Ms: 1.0, p95Ms: 2.0, maxMs: 2.0))
            #expect(snap.totalPipeline == StageLatencyStats(p50Ms: 5.0, p95Ms: 9.0, maxMs: 9.0))

            #expect(await coordinator.requestKeyframe(ownerID: owner) == .requested)
            try await waitUntil { sentCount.withLock { $0 } == 3 }
            let afterStillKeyframe = await coordinator.pipelineLatencySnapshot
            #expect(afterStillKeyframe.totalRecordedFrames == 3)
            #expect(afterStillKeyframe.queueDelay == StageLatencyStats(p50Ms: 1.0, p95Ms: 2.0, maxMs: 2.0))
            #expect(afterStillKeyframe.encodeDuration == StageLatencyStats(p50Ms: 3.0, p95Ms: 5.0, maxMs: 5.0))
            #expect(afterStillKeyframe.totalPipeline == StageLatencyStats(p50Ms: 5.0, p95Ms: 9.0, maxMs: 9.0))

            await coordinator.stop(ownerID: owner)
            #expect(await coordinator.pipelineLatencySnapshot == afterStillKeyframe)

            _ = try await coordinator.start(
                ownerID: owner,
                displayID: 9,
                codec: .hevc,
                profile: .localNetwork
            ) { _ in }
            #expect(await coordinator.pipelineLatencySnapshot == .empty)
            await coordinator.stop(ownerID: owner)
        }

        @Test("Frame fence blocks stale button reads until a newer frame arrives or timeout settles")
        func frameFenceBlocksStaleButtonReads() async throws {
            let display = DisplayDescriptor(id: 11, name: "Main", width: 320, height: 180, scaleFactor: 1)
            let source = FenceStubCaptureSource(displays: [display])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in FenceStubEncoder() }
            )
            let owner = UUID()
            let sentCount = Mutex(0)
            _ = try await coordinator.start(
                ownerID: owner,
                displayID: 11,
                codec: .hevc,
                profile: .localNetwork
            ) { _ in
                sentCount.withLock { $0 += 1 }
            }
            let area = try PictureFrame(x: 1000, y: 1000, width: 20000, height: 20000)
            try await source.emit(makeBuffer(width: 320, height: 180, fill: 0x30), timestampUs: 1000)
            try await waitUntil { sentCount.withLock { $0 } == 1 }

            await coordinator.advanceFrameFence()
            #expect(await coordinator.currentFrameFence.requiredAfterTimestampUs == 1000)

            let staleStrict = await coordinator.sharedButton(
                area,
                ownerID: owner,
                revision: 1,
                freshness: .waitForFresh(timeout: .milliseconds(30), requireFresh: true),
                while: { true }
            )
            #expect(staleStrict == nil)

            let staticSettle = await coordinator.sharedButton(
                area,
                ownerID: owner,
                revision: 1,
                freshness: .waitForFresh(timeout: .milliseconds(25), requireFresh: false),
                while: { true }
            )
            #expect(staticSettle.flatMap(firstPixelByte) == 0x30)

            let waitingRead = Task {
                await coordinator.sharedButton(
                    area,
                    ownerID: owner,
                    revision: 1,
                    freshness: .waitForFresh(timeout: .seconds(2), requireFresh: true),
                    while: { true }
                )
            }
            let freshBuffer = try makeBuffer(width: 320, height: 180, fill: 0xC0)
            await source.emit(freshBuffer, timestampUs: 2000)
            #expect(await waitingRead.value.flatMap(firstPixelByte) == 0xC0)
            await coordinator.stop(ownerID: owner)
        }

        @Test("Stopping capture wakes pending fresh-frame waiters immediately")
        func stopWakesPendingFreshFrameWaiters() async throws {
            let display = DisplayDescriptor(id: 12, name: "Main", width: 320, height: 180, scaleFactor: 1)
            let source = FenceStubCaptureSource(displays: [display])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in FenceStubEncoder() }
            )
            let owner = UUID()
            let sentCount = Mutex(0)
            _ = try await coordinator.start(
                ownerID: owner,
                displayID: 12,
                codec: .hevc,
                profile: .localNetwork
            ) { _ in
                sentCount.withLock { $0 += 1 }
            }
            try await source.emit(makeBuffer(width: 320, height: 180, fill: 0x30), timestampUs: 500)
            try await waitUntil { sentCount.withLock { $0 } == 1 }

            await coordinator.advanceFrameFence()
            let stoppedWait = Task {
                await coordinator.waitForFreshFrame(ownerID: owner, revision: 1, timeout: .seconds(2), while: { true })
            }
            await coordinator.stop(ownerID: owner)
            #expect(await stoppedWait.value == false)
        }

        private func firstPixelByte(_ image: CGImage) -> UInt8? {
            guard let data = image.dataProvider?.data, CFDataGetLength(data) > 0,
                  let ptr = CFDataGetBytePtr(data) else { return nil }
            return ptr[0]
        }

        private func makeBuffer(width: Int, height: Int, fill: UInt8) throws -> CapturedPixelBuffer {
            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                nil,
                &pixelBuffer
            )
            try #require(status == kCVReturnSuccess)
            let unwrapped = try #require(pixelBuffer)
            CVPixelBufferLockBaseAddress(unwrapped, [])
            defer { CVPixelBufferUnlockBaseAddress(unwrapped, []) }
            if let base = CVPixelBufferGetBaseAddress(unwrapped) {
                memset(base, Int32(fill), CVPixelBufferGetBytesPerRow(unwrapped) * height)
            }
            return CapturedPixelBuffer(unwrapped)
        }
    }

    private final class StepClock: Sendable {
        private let state: Mutex<(values: [UInt64], index: Int)>

        init(_ values: [UInt64]) {
            state = Mutex((values, 0))
        }

        func next() -> UInt64 {
            state.withLock { state in
                guard !state.values.isEmpty else { return 0 }
                let idx = min(state.index, state.values.count - 1)
                state.index += 1
                return state.values[idx]
            }
        }
    }

    private actor FenceStubCaptureSource: DisplayCaptureSource {
        private let displays: [DisplayDescriptor]
        private var callback: (@Sendable (CapturedPixelBuffer, UInt64) -> Void)?

        init(displays: [DisplayDescriptor]) {
            self.displays = displays
        }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            displays
        }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            callback = onFrame
        }

        func stopCapture(streamID _: UUID?) async {
            callback = nil
        }

        func emit(_ buffer: CapturedPixelBuffer, timestampUs: UInt64) {
            callback?(buffer, timestampUs)
        }
    }

    private actor FenceStubEncoder: VideoFrameEncoder {
        private var seq: UInt64 = 0

        func encodeFrame(
            pixelBuffer: CapturedPixelBuffer,
            presentationTimestampUs: UInt64,
            forceKeyframe: Bool
        ) async throws(CaptureError) -> VideoFramePacket {
            defer { seq &+= 1 }
            guard let packet = try? VideoFramePacket(
                surfaceRevision: 1,
                sequence: seq,
                timestampUs: presentationTimestampUs,
                codec: .hevc,
                isKeyframe: forceKeyframe || seq == 0,
                width: UInt16(pixelBuffer.width),
                height: UInt16(pixelBuffer.height),
                payload: Data([0x00, 0x00, 0x00, 0x01, 0x40])
            ) else {
                throw .encoderInvalidated
            }
            return packet
        }

        func requestNextKeyframe() async {}
        func updateRate(bitrateBps _: Int, fps _: Int) async throws(CaptureError) {}
        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool { false }
        func invalidate() async {}
    }
#endif
