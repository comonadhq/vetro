#if os(macOS)
    import CoreProtocol
    import CoreVideo
    import Foundation
    import RateControl
    import Synchronization
    import Testing
    import VideoToolbox
    @testable import CapturePipeline

    @Suite("CaptureSessionCoordinator Congestion Fencing and Keyframe Latch")
    struct CaptureCongestionFencingTests {
        @Test("Failed updateRate leaves controller rate unapplied and fences stale updates across display switch")
        func failedUpdateRateUnappliedAndDisplaySwitchFencesStaleUpdates() async throws {
            let source = TwoDisplayCaptureStub()
            let encoder1 = GatedRateEncoder(shouldFailRateUpdate: true)
            let encoder2 = GatedRateEncoder(shouldFailRateUpdate: false)
            let createdCount = LockedCounter()
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ throws(CaptureError) in
                    let index = createdCount.next()
                    return index == 1 ? encoder1 : encoder2
                }
            )
            let ownerID = UUID()
            _ = try await coordinator.start(
                ownerID: ownerID,
                displayID: 1,
                codec: .hevc,
                profile: .cloudflareTunnel,
                onEncodedPacket: { _ in }
            )

            let failedResult = await coordinator.reportCongestion(
                CongestionSnapshot(rttMs: 60, pendingMediaFrames: 0, packetLossRatio: 0.02),
                ownerID: ownerID
            )
            #expect(failedResult == nil)
            let currentRateAfterFail = await coordinator.currentTargetBitrateBps
            #expect(currentRateAfterFail == TransportProfile.cloudflareTunnel.initialBitrateBps)

            await encoder1.armUpdateGate(shouldFail: false)
            let suspendedUpdate = Task {
                await coordinator.reportCongestion(
                    CongestionSnapshot(rttMs: 250, pendingMediaFrames: 1, packetLossRatio: 0.05),
                    ownerID: ownerID
                )
            }
            await encoder1.waitUntilUpdateEntered()

            _ = try await coordinator.start(ownerID: ownerID, displayID: 2, surfaceRevision: 2) { _ in }
            await encoder1.releaseUpdateGate()
            let staleResult = await suspendedUpdate.value
            #expect(staleResult == nil)
            let encoder2Updates = await encoder2.recordedUpdates
            #expect(encoder2Updates.isEmpty)
            let encoder2Keyframes = await encoder2.keyframeRequestCount
            #expect(encoder2Keyframes == 0)
        }

        @Test("Recovery latch stays active across plain send decision until qualifying keyframe encodes")
        func recoveryLatchSurvivesSendDecisionUntilKeyframeEncodes() async throws {
            let source = TwoDisplayCaptureStub()
            let encoder = GatedRateEncoder(shouldFailRateUpdate: false)
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ throws(CaptureError) in encoder }
            )
            let ownerID = UUID()
            let emitted = EmittedPacketRecorder()
            _ = try await coordinator.start(
                ownerID: ownerID,
                displayID: 1,
                codec: .hevc,
                profile: .cloudflareTunnel,
                onEncodedPacket: { packet in
                    await emitted.record(packet)
                }
            )

            let congested = await coordinator.reportCongestion(
                CongestionSnapshot(rttMs: 90, pendingMediaFrames: 1, packetLossRatio: 0),
                ownerID: ownerID
            )
            #expect(congested?.frameAction == .dropDeltaAndWaitForKeyframe)

            let recovered = await coordinator.reportCongestion(
                CongestionSnapshot(rttMs: 50, pendingMediaFrames: 0, packetLossRatio: 0),
                ownerID: ownerID
            )
            #expect(recovered?.frameAction == .forceKeyframe)

            let sendDecision = await coordinator.reportCongestion(
                CongestionSnapshot(rttMs: 45, pendingMediaFrames: 0, packetLossRatio: 0),
                ownerID: ownerID
            )
            #expect(sendDecision?.frameAction == .send)

            let pixelBuffer = try makeBlankPixelBuffer()
            await source.emit(pixelBuffer, timestampUs: 1000)
            try await waitUntil { await !emitted.packets.isEmpty }
            let packets = await emitted.packets
            #expect(packets.count == 1)
            #expect(packets.first?.isKeyframe == true)
        }

        @Test("VideoToolboxEncoder rolls back earlier properties when a later updateRate write fails")
        func videoToolboxEncoderRollsBackPartialRateUpdates() async throws {
            let config = try VideoEncoderConfiguration(
                codec: .hevc,
                width: 640,
                height: 360,
                targetBitrateBps: 3_000_000,
                targetFPS: 45
            )
            let writes = Mutex<[(String, Int)]>([])
            let failKey = Mutex<CFString?>(kVTCompressionPropertyKey_ExpectedFrameRate)
            let encoder = try VideoToolboxEncoder(configuration: config) { session, key, value in
                let num = (value as? NSNumber)?.intValue ?? -1
                if let target = failKey.withLock({ $0 }), CFEqual(key, target) {
                    return kVTPropertyNotSupportedErr
                }
                writes.withLock { $0.append((key as String, num)) }
                return VTSessionSetProperty(session, key: key, value: value)
            }
            defer { Task { await encoder.invalidate() } }

            do {
                try await encoder.updateRate(bitrateBps: 1_800_000, fps: 30)
                Issue.record("Expected updateRate to fail on ExpectedFrameRate")
            } catch {
                #expect(error == CaptureError.encoderSetupFailed(kVTPropertyNotSupportedErr))
            }
            let afterSecondFail = writes.withLock { $0 }
            #expect(afterSecondFail.last?.0 == (kVTCompressionPropertyKey_AverageBitRate as String))
            #expect(afterSecondFail.last?.1 == 3_000_000)

            writes.withLock { $0.removeAll() }
            failKey.withLock { $0 = kVTCompressionPropertyKey_MaxKeyFrameInterval }
            do {
                try await encoder.updateRate(bitrateBps: 1_500_000, fps: 25)
                Issue.record("Expected updateRate to fail on MaxKeyFrameInterval")
            } catch {
                #expect(error == CaptureError.encoderSetupFailed(kVTPropertyNotSupportedErr))
            }
            let afterThirdFail = writes.withLock { $0 }
            let restoredBitrate = afterThirdFail.last { $0.0 == (kVTCompressionPropertyKey_AverageBitRate as String) }?
                .1
            let restoredFPS = afterThirdFail.last { $0.0 == (kVTCompressionPropertyKey_ExpectedFrameRate as String) }?.1
            #expect(restoredBitrate == 3_000_000)
            #expect(restoredFPS == 45)
        }

        @Test("VideoToolboxEncoder invalidates session when updateRate rollback restore fails")
        func videoToolboxEncoderInvalidatesWhenRollbackRestoreFails() async throws {
            let config = try VideoEncoderConfiguration(
                codec: .hevc,
                width: 640,
                height: 360,
                targetBitrateBps: 3_000_000,
                targetFPS: 45
            )
            let calls = Mutex<Int>(0)
            let encoder = try VideoToolboxEncoder(configuration: config) { session, key, value in
                let index = calls.withLock { count -> Int in
                    count += 1
                    return count
                }
                if index == 1 {
                    return VTSessionSetProperty(session, key: key, value: value)
                }
                return kVTPropertyNotSupportedErr
            }
            defer { Task { await encoder.invalidate() } }

            await #expect(throws: CaptureError.encoderSetupFailed(kVTPropertyNotSupportedErr)) {
                try await encoder.updateRate(bitrateBps: 1_800_000, fps: 30)
            }
            await #expect(throws: CaptureError.encoderInvalidated) {
                _ = try await encoder.allowFrameReorderingProperty()
            }
        }
    }

    private final class LockedCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            return count
        }
    }

    private actor EmittedPacketRecorder {
        private(set) var packets: [VideoFramePacket] = []

        func record(_ packet: VideoFramePacket) {
            packets.append(packet)
        }
    }

    private actor GatedRateEncoder: VideoFrameEncoder {
        private var shouldFailRateUpdate: Bool
        private var gateArmed = false
        private var enteredWaiter: CheckedContinuation<Void, Never>?
        private var releaseWaiter: CheckedContinuation<Void, Never>?
        private var enteredUpdate = false
        private var sequence: UInt64 = 0
        private(set) var recordedUpdates: [(Int, Int)] = []
        private(set) var keyframeRequestCount = 0

        init(shouldFailRateUpdate: Bool) {
            self.shouldFailRateUpdate = shouldFailRateUpdate
        }

        func armUpdateGate(shouldFail: Bool) {
            shouldFailRateUpdate = shouldFail
            gateArmed = true
            enteredUpdate = false
        }

        func waitUntilUpdateEntered() async {
            if enteredUpdate {
                return
            }
            await withCheckedContinuation { continuation in
                if enteredUpdate {
                    continuation.resume()
                } else {
                    enteredWaiter = continuation
                }
            }
        }

        func releaseUpdateGate() {
            gateArmed = false
            let waiter = releaseWaiter
            releaseWaiter = nil
            waiter?.resume()
        }

        func encodeFrame(
            pixelBuffer _: CapturedPixelBuffer,
            presentationTimestampUs: UInt64,
            forceKeyframe: Bool
        ) async throws(CaptureError) -> VideoFramePacket {
            sequence &+= 1
            do {
                return try VideoFramePacket(
                    sequence: sequence,
                    timestampUs: presentationTimestampUs,
                    codec: .hevc,
                    isKeyframe: forceKeyframe,
                    width: 64,
                    height: 64,
                    payload: Data([0x01, 0x02, 0x03])
                )
            } catch {
                throw .encodingFailed(-1)
            }
        }

        func updateRate(bitrateBps: Int, fps: Int) async throws(CaptureError) {
            if gateArmed {
                enteredUpdate = true
                let notify = enteredWaiter
                enteredWaiter = nil
                notify?.resume()
                await withCheckedContinuation { continuation in
                    if !gateArmed {
                        continuation.resume()
                    } else {
                        releaseWaiter = continuation
                    }
                }
            }
            if shouldFailRateUpdate {
                throw .encodingFailed(-1)
            }
            recordedUpdates.append((bitrateBps, fps))
        }

        func requestNextKeyframe() async {
            keyframeRequestCount += 1
        }

        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
            false
        }

        func invalidate() async {}
    }

    private actor TwoDisplayCaptureStub: DisplayCaptureSource {
        let displays = [
            DisplayDescriptor(id: 1, name: "Main", width: 1280, height: 720, scaleFactor: 1),
            DisplayDescriptor(id: 2, name: "Secondary", width: 1280, height: 720, scaleFactor: 1)
        ]
        private var streams: [UUID: @Sendable (CapturedPixelBuffer, UInt64) -> Void] = [:]

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            displays
        }

        func startCapture(
            streamID: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            streams[streamID] = onFrame
        }

        func stopCapture(streamID: UUID?) async {
            if let streamID {
                streams.removeValue(forKey: streamID)
            } else {
                streams.removeAll()
            }
        }

        func emit(_ buffer: CapturedPixelBuffer, timestampUs: UInt64) {
            for callback in streams.values {
                callback(buffer, timestampUs)
            }
        }
    }

    private func makeBlankPixelBuffer() throws -> CapturedPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            64,
            64,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            throw CaptureError.encodingFailed(status)
        }
        return CapturedPixelBuffer(buffer)
    }
#endif
