#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import CoreVideo
    import Foundation
    import RateControl
    import Synchronization
    import Testing

    @Suite("CapturePipeline VideoToolbox and Coordinator Tests", .timeLimit(.minutes(1)))
    struct CapturePipelineTests {
        @Test(
            "VideoToolboxEncoder emits low-latency frames with AllowFrameReordering == false [control:host-capture-vt]",
            arguments: [VideoCodec.hevc, VideoCodec.h264]
        )
        func videoToolboxEncoderEmitsLowLatencyPacketsWithoutReordering(codec: VideoCodec) async throws {
            let config = try VideoEncoderConfiguration(
                codec: codec,
                width: 640,
                height: 360,
                targetBitrateBps: 4_000_000,
                targetFPS: 60
            )
            #expect(config.allowFrameReordering == false)

            let encoder = try VideoToolboxEncoder(configuration: config)
            let sessionReordering = try await encoder.allowFrameReorderingProperty()
            #expect(sessionReordering == false)

            let frame1 = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0x20)
            let packet1 = try await encoder.encodeFrame(
                pixelBuffer: frame1,
                presentationTimestampUs: 1_000_000,
                forceKeyframe: true
            )
            #expect(packet1.sequence == 0)
            #expect(packet1.codec == codec)
            #expect(packet1.isKeyframe)
            #expect(packet1.width == 640)
            #expect(packet1.height == 360)
            #expect(packet1.payload.prefix(4) == Data([0x00, 0x00, 0x00, 0x01]))
            #expect(packet1.payload.count > 16)

            let frame2 = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0x80)
            let packet2 = try await encoder.encodeFrame(
                pixelBuffer: frame2,
                presentationTimestampUs: 1_016_667,
                forceKeyframe: false
            )
            #expect(packet2.sequence == 1)
            #expect(packet2.payload.prefix(4) == Data([0x00, 0x00, 0x00, 0x01]))

            try await encoder.updateRate(bitrateBps: 2_000_000, fps: 30)
            await encoder.requestNextKeyframe()

            let frame3 = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0xC0)
            let packet3 = try await encoder.encodeFrame(
                pixelBuffer: frame3,
                presentationTimestampUs: 1_050_000,
                forceKeyframe: false
            )
            #expect(packet3.sequence == 2)
            #expect(packet3.isKeyframe)

            await encoder.invalidate()
            await #expect(throws: CaptureError.encoderInvalidated) {
                _ = try await encoder.encodeFrame(
                    pixelBuffer: frame3,
                    presentationTimestampUs: 1_066_667,
                    forceKeyframe: false
                )
            }
        }

        @Test(
            "CaptureSessionCoordinator streams real VideoToolbox frames, handles congestion, and drops post-stop frames"
        )
        func coordinatorStreamsFramesAppliesCongestionAndStopsCleanly() async throws {
            let display = DisplayDescriptor(id: 7, name: "Built-in Display", width: 640, height: 360, scaleFactor: 2)
            let fakeSource = FakeDisplayCaptureSource(displays: [display])
            let coordinator = CaptureSessionCoordinator(captureSource: fakeSource)

            let receivedPackets = Mutex<[VideoFramePacket]>([])
            let startedDisplay = try await coordinator.start(
                displayID: 7,
                codec: .hevc,
                profile: .cloudflareTunnel,
                onEncodedPacket: { packet in
                    receivedPackets.withLock { $0.append(packet) }
                }
            )
            #expect(startedDisplay == display)
            #expect(await coordinator.isCapturing)

            let buffer1 = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0x30)
            await fakeSource.emitFrame(buffer1, timestampUs: 100_000)
            try await waitUntil { receivedPackets.withLock { $0.count } >= 1 }
            #expect(receivedPackets.withLock { $0.first?.isKeyframe } == true)

            let congested = await coordinator.reportCongestion(
                CongestionSnapshot(rttMs: 190, pendingMediaFrames: 1, packetLossRatio: 0.0)
            )
            #expect(congested.frameAction == .dropDeltaAndWaitForKeyframe)

            let buffer2 = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0x60)
            await fakeSource.emitFrame(buffer2, timestampUs: 120_000)
            try await waitUntil { await coordinator.droppedFrameCount == 1 }
            #expect(receivedPackets.withLock { $0.count } == 1)

            let recovered = await coordinator.reportCongestion(
                CongestionSnapshot(rttMs: 25, pendingMediaFrames: 0, packetLossRatio: 0.0)
            )
            #expect(recovered.frameAction == .forceKeyframe)

            let buffer3 = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0x90)
            await fakeSource.emitFrame(buffer3, timestampUs: 140_000)
            try await waitUntil { receivedPackets.withLock { $0.count } >= 2 }
            #expect(receivedPackets.withLock { $0[1].isKeyframe } == true)

            await coordinator.stop()
            #expect(await coordinator.isCapturing == false)

            let buffer4 = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0xB0)
            await fakeSource.emitLateFrameAfterStop(buffer4, timestampUs: 160_000)
            try await Task.sleep(for: .milliseconds(25))
            #expect(receivedPackets.withLock { $0.count } == 2)
        }

        @Test("VideoEncoderConfiguration rejects non-positive dimensions, frame rate, and bitrate")
        func encoderConfigurationValidatesBounds() {
            #expect(throws: CaptureError.invalidDimensions(width: 0, height: 360)) {
                _ = try VideoEncoderConfiguration(
                    codec: .hevc,
                    width: 0,
                    height: 360,
                    targetBitrateBps: 4_000_000,
                    targetFPS: 60
                )
            }
            #expect(throws: CaptureError.invalidFrameRate(0)) {
                _ = try VideoEncoderConfiguration(
                    codec: .hevc,
                    width: 640,
                    height: 360,
                    targetBitrateBps: 4_000_000,
                    targetFPS: 0
                )
            }
            #expect(throws: CaptureError.invalidBitrate(100)) {
                _ = try VideoEncoderConfiguration(
                    codec: .hevc,
                    width: 640,
                    height: 360,
                    targetBitrateBps: 100,
                    targetFPS: 60
                )
            }
        }

        @Test("CaptureSessionCoordinator fails with typed errors when display is missing or permission is denied")
        func coordinatorSurfacesMissingDisplayAndPermissionErrors() async {
            let emptySource = FakeDisplayCaptureSource(displays: [])
            let coordinator = CaptureSessionCoordinator(captureSource: emptySource)
            await #expect(throws: CaptureError.noDisplaysAvailable) {
                _ = try await coordinator.start(displayID: nil, codec: .hevc, profile: .localNetwork) { _ in }
            }

            let deniedSource = FakeDisplayCaptureSource(displays: [], injectedError: .screenRecordingPermissionDenied)
            let deniedCoordinator = CaptureSessionCoordinator(captureSource: deniedSource)
            await #expect(throws: CaptureError.screenRecordingPermissionDenied) {
                _ = try await deniedCoordinator.start(displayID: nil, codec: .hevc, profile: .localNetwork) { _ in }
            }
        }

        @Test("stop during display enumeration prevents start from opening capture afterward")
        func stopDuringListDisplaysPreventsLateCaptureStart() async throws {
            let display = DisplayDescriptor(id: 7, name: "Built-in Display", width: 640, height: 360, scaleFactor: 2)
            let gatedSource = FakeDisplayCaptureSource(displays: [display])
            await gatedSource.armListDisplaysGate()
            let coordinator = CaptureSessionCoordinator(captureSource: gatedSource)

            let startTask = Task {
                try await coordinator.start(displayID: 7, codec: .hevc, profile: .localNetwork) { _ in }
            }
            try await waitUntil { await gatedSource.isWaitingInListDisplays }

            await coordinator.stop()
            await gatedSource.releaseListDisplaysGate()

            do {
                _ = try await startTask.value
                Issue.record("start() must fail after stop() completed during listDisplays()")
            } catch CaptureError.encoderInvalidated {}
            #expect(await coordinator.isCapturing == false)
            #expect(await gatedSource.startCaptureCallCount == 0)
        }

        @Test("Superseded start cleanup stops only its own stream and keeps the newer stream active")
        func supersededStartCleanupDoesNotStopNewerStream() async throws {
            let display = DisplayDescriptor(id: 7, name: "Built-in Display", width: 640, height: 360, scaleFactor: 2)
            let gatedSource = FakeDisplayCaptureSource(displays: [display])
            await gatedSource.armFirstStartCaptureGate()
            let coordinator = CaptureSessionCoordinator(captureSource: gatedSource)

            let firstOwner = UUID()
            let secondOwner = UUID()
            let firstTask = Task {
                try await coordinator.start(
                    ownerID: firstOwner,
                    displayID: 7,
                    codec: .hevc,
                    profile: .localNetwork
                ) { _ in }
            }
            try await waitUntil { await gatedSource.isWaitingInStartCapture }

            let packets = Mutex<[VideoFramePacket]>([])
            _ = try await coordinator.start(
                ownerID: secondOwner,
                displayID: 7,
                codec: .hevc,
                profile: .localNetwork
            ) { packet in
                packets.withLock { $0.append(packet) }
            }
            #expect(await coordinator.isCapturing)

            await gatedSource.releaseStartCaptureGate()
            do {
                _ = try await firstTask.value
                Issue.record("Superseded start() must throw encoderInvalidated")
            } catch CaptureError.encoderInvalidated {}

            await coordinator.stop(ownerID: firstOwner)
            let buffer = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0x40)
            await gatedSource.emitFrame(buffer, timestampUs: 200_000)
            try await waitUntil { packets.withLock { $0.count } >= 1 }
            #expect(await coordinator.isCapturing)
            await coordinator.stop(ownerID: secondOwner)
            #expect(await coordinator.isCapturing == false)
        }

        @Test("Owner-scoped stop during listDisplays does not invoke unscoped stopCapture(nil)")
        func ownerScopedStopDuringListDisplaysDoesNotStopAllStreams() async throws {
            let display = DisplayDescriptor(id: 7, name: "Built-in Display", width: 640, height: 360, scaleFactor: 2)
            let gatedSource = FakeDisplayCaptureSource(displays: [display])
            await gatedSource.armListDisplaysGate()
            let coordinator = CaptureSessionCoordinator(captureSource: gatedSource)

            let firstOwner = UUID()
            let firstTask = Task {
                try await coordinator.start(
                    ownerID: firstOwner,
                    displayID: 7,
                    codec: .hevc,
                    profile: .localNetwork
                ) { _ in }
            }
            try await waitUntil { await gatedSource.isWaitingInListDisplays }

            await coordinator.stop(ownerID: firstOwner)
            await gatedSource.releaseListDisplaysGate()
            do {
                _ = try await firstTask.value
                Issue.record("Stopped start() must fail with encoderInvalidated")
            } catch CaptureError.encoderInvalidated {}

            #expect(await gatedSource.unscopedStopCallCount == 0)
            let secondOwner = UUID()
            let packets = Mutex<[VideoFramePacket]>([])
            _ = try await coordinator.start(
                ownerID: secondOwner,
                displayID: 7,
                codec: .hevc,
                profile: .localNetwork
            ) { packet in
                packets.withLock { $0.append(packet) }
            }
            let buffer = try makeSyntheticPixelBuffer(width: 640, height: 360, fillByte: 0x50)
            await gatedSource.emitFrame(buffer, timestampUs: 300_000)
            try await waitUntil { packets.withLock { $0.count } >= 1 }
            await coordinator.stop(ownerID: secondOwner)
        }
    }

    private actor FakeDisplayCaptureSource: DisplayCaptureSource {
        private let displays: [DisplayDescriptor]
        private let injectedError: CaptureError?
        private var streams: [UUID: @Sendable (CapturedPixelBuffer, UInt64) -> Void] = [:]
        private var lastCallback: (@Sendable (CapturedPixelBuffer, UInt64) -> Void)?
        private var listGateArmed = false
        private var listGateWaiter: CheckedContinuation<Void, Never>?
        private var startGateArmed = false
        private var startGateWaiter: CheckedContinuation<Void, Never>?
        private(set) var isWaitingInListDisplays = false
        private(set) var isWaitingInStartCapture = false
        private(set) var startCaptureCallCount = 0
        private(set) var unscopedStopCallCount = 0

        init(displays: [DisplayDescriptor], injectedError: CaptureError? = nil) {
            self.displays = displays
            self.injectedError = injectedError
        }

        func armListDisplaysGate() {
            listGateArmed = true
        }

        func releaseListDisplaysGate() {
            listGateArmed = false
            isWaitingInListDisplays = false
            if let waiter = listGateWaiter {
                listGateWaiter = nil
                waiter.resume()
            }
        }

        func armFirstStartCaptureGate() {
            startGateArmed = true
        }

        func releaseStartCaptureGate() {
            startGateArmed = false
            isWaitingInStartCapture = false
            if let waiter = startGateWaiter {
                startGateWaiter = nil
                waiter.resume()
            }
        }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            if listGateArmed {
                isWaitingInListDisplays = true
                await withCheckedContinuation { continuation in
                    listGateWaiter = continuation
                }
            }
            if let injectedError {
                throw injectedError
            }
            return displays
        }

        func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            startCaptureCallCount += 1
            if startGateArmed {
                startGateArmed = false
                isWaitingInStartCapture = true
                await withCheckedContinuation { continuation in
                    startGateWaiter = continuation
                }
            }
            if let injectedError {
                throw injectedError
            }
            guard displays.contains(where: { $0.id == displayID }) else {
                throw .displayNotFound(displayID)
            }
            streams[streamID] = onFrame
            lastCallback = onFrame
        }

        func stopCapture(streamID: UUID?) async {
            if let streamID {
                streams.removeValue(forKey: streamID)
            } else {
                unscopedStopCallCount += 1
                streams.removeAll()
            }
        }

        func emitFrame(_ buffer: CapturedPixelBuffer, timestampUs: UInt64) {
            for callback in streams.values {
                callback(buffer, timestampUs)
            }
        }

        func emitLateFrameAfterStop(_ buffer: CapturedPixelBuffer, timestampUs: UInt64) {
            lastCallback?(buffer, timestampUs)
        }
    }

    private func makeSyntheticPixelBuffer(
        width: Int,
        height: Int,
        fillByte: UInt8
    ) throws -> CapturedPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            throw CaptureError.encodingFailed(status)
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        if let baseAddress = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            memset(baseAddress, Int32(fillByte), bytesPerRow * height)
        }
        return CapturedPixelBuffer(buffer)
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @Sendable () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting for async capture condition")
    }
#endif
