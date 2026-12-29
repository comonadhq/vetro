#if os(macOS)
    import CoreGraphics
    import CoreProtocol
    import CoreVideo
    import Foundation
    import InputEngine
    import RateControl
    import Synchronization
    import Testing
    @testable import CapturePipeline

    @Suite("The current picture of a still Mac screen", .timeLimit(.minutes(1)))
    struct CaptureStillScreenTests {
        @Test("A button image uses the shared picture of this session only [control:ask-shared-button]")
        func buttonUsesSentFrame() async throws {
            let rig = try await StillScreenRig()
            let area = try PictureFrame(x: 0, y: 0, width: 32768, height: 16384)
            func image(_ id: UUID, _ revision: UInt64, _ allowed: Bool) async -> CGImage? {
                await rig.coordinator.sharedButton(area, ownerID: id, revision: revision, while: { allowed })
            }
            #expect(await image(rig.ownerID, 1, true) == nil)
            await rig.gate.close()
            try await rig.source.emit(makeStillBuffer(), timestampUs: 1000)
            await rig.gate.waitUntilEntered()
            #expect(await image(rig.ownerID, 1, true) == nil)
            await rig.gate.open()
            try await waitUntil { await rig.coordinator.latestFrame?.isSent == true }
            let crop = try #require(await image(rig.ownerID, 1, true))
            #expect(crop.width == 32 && crop.height == 16)
            #expect(await image(UUID(), 1, true) == nil)
            #expect(await image(rig.ownerID, 2, true) == nil)
            #expect(await image(rig.ownerID, 1, false) == nil)
            await rig.coordinator.stop(ownerID: rig.ownerID)
            #expect(await image(rig.ownerID, 1, true) == nil)
        }

        @Test("A request on a still screen sends the current picture [control:host-still-screen-request]")
        func requestOnAStillScreenSendsTheCurrentPicture() async throws {
            let rig = try await StillScreenRig()
            try await rig.source.emit(makeStillBuffer(), timestampUs: 1000)
            try await waitUntil { rig.sent.count == 1 }

            #expect(await rig.coordinator.requestKeyframe(ownerID: rig.ownerID) == .requested)
            try await waitUntil { rig.sent.count == 2 }
            #expect(rig.sent.map(\.timestampUs) == [1000, 1001])
            #expect(rig.sent.map(\.isKeyframe) == [true, true])
        }

        @Test("The last change that comes during a send goes out after it [control:host-last-change-arrives]")
        func lastChangeDuringASendGoesOutAfterIt() async throws {
            let rig = try await StillScreenRig()
            await rig.gate.close()
            try await rig.source.emit(makeStillBuffer(), timestampUs: 1000)
            await rig.gate.waitUntilEntered()
            try await rig.source.emit(makeStillBuffer(), timestampUs: 2000)
            try await waitUntil { await rig.coordinator.droppedFrameCount == 1 }
            try await rig.source.emit(makeStillBuffer(), timestampUs: 3000)
            try await waitUntil { await rig.coordinator.droppedFrameCount == 2 }

            await rig.gate.open()
            try await waitUntil { rig.sent.count == 2 }
            #expect(rig.sent.map(\.timestampUs) == [1000, 3000])
            #expect(rig.sent.map(\.isKeyframe) == [true, false])
        }

        @Test("A slow connection that recovers gets the newest picture [control:host-still-screen-recovery]")
        func recoveredConnectionGetsTheNewestPicture() async throws {
            let rig = try await StillScreenRig()
            try await rig.source.emit(makeStillBuffer(), timestampUs: 1000)
            try await waitUntil { rig.sent.count == 1 }
            let slow = CongestionSnapshot(rttMs: 190, pendingMediaFrames: 1, packetLossRatio: 0)
            let decision = await rig.coordinator.reportCongestion(slow, ownerID: rig.ownerID)
            #expect(decision?.frameAction == .dropDeltaAndWaitForKeyframe)
            try await rig.source.emit(makeStillBuffer(), timestampUs: 2000)
            try await waitUntil { await rig.coordinator.droppedFrameCount == 1 }

            let recovered = CongestionSnapshot(rttMs: 25, pendingMediaFrames: 0, packetLossRatio: 0)
            #expect(await rig.coordinator.reportCongestion(recovered, ownerID: rig.ownerID)?
                .frameAction == .forceKeyframe)
            try await waitUntil { rig.sent.count == 2 }
            #expect(rig.sent.map(\.timestampUs) == [1000, 2000])
            #expect(rig.sent.map(\.isKeyframe) == [true, true])
        }

        @Test("A slow connection that lost nothing gets no picture again [control:host-still-screen-no-repeat]")
        func slowConnectionThatLostNothingGetsNoPictureAgain() async throws {
            let rig = try await StillScreenRig()
            try await rig.source.emit(makeStillBuffer(), timestampUs: 1000)
            try await waitUntil { rig.sent.count == 1 }
            for _ in 0 ..< 3 {
                for pending in [1, 0] {
                    let sample = CongestionSnapshot(rttMs: 25, pendingMediaFrames: pending, packetLossRatio: 0)
                    _ = await rig.coordinator.reportCongestion(sample, ownerID: rig.ownerID)
                }
            }
            try await Task.sleep(for: .milliseconds(30))
            #expect(rig.sent.map(\.timestampUs) == [1000])

            let gap = CongestionSnapshot(
                rttMs: 25,
                pendingMediaFrames: 0,
                packetLossRatio: 0,
                hasUnrecoveredGap: true
            )
            _ = await rig.coordinator.reportCongestion(gap, ownerID: rig.ownerID)
            try await waitUntil { rig.sent.count == 2 }
            #expect(rig.sent.map(\.isKeyframe) == [true, true])
        }

        @Test("The Host tries a picture 3 times when the encoder drops it [control:host-encoder-drop]")
        func hostTriesAPictureThreeTimes() async throws {
            let rig = try await StillScreenRig()
            await rig.encoder.dropNext(2)
            try await rig.source.emit(makeStillBuffer(), timestampUs: 1000)
            try await waitUntil { rig.sent.count == 1 }
            #expect(await rig.encoder.callCount == 3)

            await rig.encoder.dropNext(100)
            #expect(await rig.coordinator.requestKeyframe(ownerID: rig.ownerID) == .requested)
            try await waitUntil { await rig.encoder.callCount == 6 }
            try await Task.sleep(for: .milliseconds(60))
            #expect(await rig.encoder.callCount == 6)
            #expect(rig.sent.count == 1)
        }

        @Test(
            "A new capture and a new surface send no picture from before [control:host-no-old-picture]",
            arguments: [true, false]
        )
        func newCaptureOrSurfaceSendsNoOldPicture(startsAgain: Bool) async throws {
            let rig = try await StillScreenRig()
            try await rig.source.emit(makeStillBuffer(), timestampUs: 1000)
            try await waitUntil { rig.sent.count == 1 }
            if startsAgain {
                try await rig.start(surfaceRevision: 2)
            } else {
                #expect(await rig.coordinator.updateSurfaceRevision(2, ownerID: rig.ownerID))
            }
            #expect(await rig.coordinator.latestFrame == nil)
            #expect(await rig.coordinator.requestKeyframe(ownerID: rig.ownerID) == .requested)

            try await rig.source.emit(makeStillBuffer(), timestampUs: 5000)
            try await waitUntil { rig.sent.count == 2 }
            #expect(rig.sent.map(\.timestampUs) == [1000, 5000])
            #expect(rig.sent.map(\.surfaceRevision) == [1, 2])

            await rig.coordinator.stop(ownerID: rig.ownerID)
            #expect(await rig.coordinator.latestFrame == nil)
        }

        @Test("A window shows its last size, and its capture ends when it closes [control:host-last-window-size]")
        func lastWindowSizeGoesOutAfterASizeChange() async throws {
            let source = StillScreenSource()
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in StillScreenEncoder() }
            )
            let ownerID = UUID()
            let inputEngine = InputEngine(
                injector: SilentInjector(),
                permissionChecker: AlwaysTrusted(),
                sessionSecurityChecker: NeverLocked()
            )
            await inputEngine.activateSession(ownerID, inputEnabled: true)
            let gate = SendGate()
            await gate.close()
            let entry = try makeStillWindowEntry()
            let sent = SentPackets()
            let isCapturingAfterClose = Mutex<Bool?>(nil)
            let callbacks = WindowSurfaceCallbacks(
                onWindowInactive: { _, _ in
                    let isCapturing = await coordinator.isCapturing
                    isCapturingAfterClose.withLock { $0 = isCapturing }
                },
                onWindowGeometryChanged: { owner, _, geometry in
                    await gate.pass()
                    let revision = UInt64(geometry.videoSize.width)
                    _ = await coordinator.updateSurfaceRevision(revision, ownerID: owner)
                }
            )
            _ = try await coordinator.startWindowSurface(
                WindowSurfaceStartRequest(ownerID: ownerID, entry: entry, callbacks: callbacks),
                inputEngine: inputEngine
            ) { sent.append($0) }

            try await source.emitWindow(makeStillBuffer(), timestampUs: 1000, geometry: makeStillGeometry(width: 640))
            try await waitUntil { sent.count == 1 }
            try await source.emitWindow(makeStillBuffer(), timestampUs: 2000, geometry: makeStillGeometry(width: 800))
            await gate.waitUntilEntered()
            try await source.emitWindow(makeStillBuffer(), timestampUs: 3000, geometry: makeStillGeometry(width: 900))
            try await waitUntil { await coordinator.droppedFrameCount == 1 }
            try await source.emitWindow(makeStillBuffer(), timestampUs: 2500, geometry: makeStillGeometry(width: 850))
            try await waitUntil { await coordinator.droppedFrameCount == 2 }

            await gate.open()
            try await waitUntil { sent.map(\.timestampUs).last == 3000 }
            #expect(sent.map(\.surfaceRevision).last == 900)

            #expect(await coordinator.latestFrame != nil)
            await source.closeWindow()
            try await waitUntil { isCapturingAfterClose.withLock { $0 != nil } }
            #expect(isCapturingAfterClose.withLock { $0 } == false)
            #expect(await coordinator.latestFrame == nil)
        }
    }

    private struct StillScreenRig {
        let source = StillScreenSource()
        let encoder = StillScreenEncoder()
        let coordinator: CaptureSessionCoordinator
        let ownerID = UUID()
        let gate = SendGate()
        let sent = SentPackets()

        init() async throws {
            coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { [encoder] _ in encoder }
            )
            try await start(surfaceRevision: 1)
        }

        func start(surfaceRevision: UInt64) async throws {
            _ = try await coordinator.start(
                ownerID: ownerID,
                displayID: 1,
                profile: .cloudflareTunnel,
                surfaceRevision: surfaceRevision
            ) { [gate, sent] packet in
                await gate.pass()
                sent.append(packet)
            }
        }
    }

    private final class SentPackets: Sendable {
        private let packets = Mutex<[VideoFramePacket]>([])

        var count: Int {
            packets.withLock { $0.count }
        }

        func append(_ packet: VideoFramePacket) {
            packets.withLock { $0.append(packet) }
        }

        func map<Value: Sendable>(_ value: @Sendable (VideoFramePacket) -> Value) -> [Value] {
            packets.withLock { $0.map(value) }
        }
    }

    private actor SendGate {
        private var isClosed = false
        private var hasEntered = false
        private var enteredWaiter: CheckedContinuation<Void, Never>?
        private var passWaiters: [CheckedContinuation<Void, Never>] = []

        func close() {
            isClosed = true
        }

        func open() {
            isClosed = false
            passWaiters.forEach { $0.resume() }
            passWaiters.removeAll()
        }

        func pass() async {
            guard isClosed else {
                return
            }
            hasEntered = true
            enteredWaiter?.resume()
            enteredWaiter = nil
            await withCheckedContinuation { passWaiters.append($0) }
        }

        func waitUntilEntered() async {
            guard !hasEntered else {
                return
            }
            await withCheckedContinuation { enteredWaiter = $0 }
        }
    }

    private actor StillScreenSource: DisplayCaptureSource, WindowCaptureSource {
        private var onDisplayFrame: (@Sendable (CapturedPixelBuffer, UInt64) -> Void)?
        private var onWindowFrame: (@Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void)?
        private var onWindowInactive: (@Sendable () -> Void)?

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            [DisplayDescriptor(id: 1, name: "Main", width: 640, height: 360, scaleFactor: 2)]
        }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            onDisplayFrame = onFrame
        }

        func stopCapture(streamID _: UUID?) async {}

        func listWindows(catalogRevision _: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
            []
        }

        func startWindowCapture(
            streamID _: UUID,
            identity _: WindowIdentity,
            configuration _: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive: @escaping @Sendable () -> Void
        ) async throws(CaptureError) {
            onWindowFrame = onFrame
            onWindowInactive = onInactive
        }

        func closeWindow() {
            onWindowInactive?()
        }

        func emit(_ buffer: CapturedPixelBuffer, timestampUs: UInt64) {
            onDisplayFrame?(buffer, timestampUs)
        }

        func emitWindow(_ buffer: CapturedPixelBuffer, timestampUs: UInt64, geometry: CapturedWindowFrameGeometry) {
            onWindowFrame?(buffer, timestampUs, geometry)
        }
    }

    private actor StillScreenEncoder: VideoFrameEncoder {
        private var sequence: UInt64 = 0
        private var dropsLeft = 0
        private(set) var callCount = 0

        func dropNext(_ count: Int) {
            dropsLeft = count
        }

        func encodeFrame(
            pixelBuffer _: CapturedPixelBuffer,
            presentationTimestampUs: UInt64,
            forceKeyframe: Bool
        ) async throws(CaptureError) -> VideoFramePacket {
            callCount += 1
            guard dropsLeft == 0 else {
                dropsLeft -= 1
                throw .encodingFailed(-1)
            }
            sequence += 1
            do {
                return try VideoFramePacket(
                    sequence: sequence,
                    timestampUs: presentationTimestampUs,
                    codec: .hevc,
                    isKeyframe: forceKeyframe,
                    width: 640,
                    height: 360,
                    payload: Data([0x00, 0x00, 0x00, 0x01, 0x40])
                )
            } catch {
                throw .protocolViolation(error)
            }
        }

        func updateRate(bitrateBps _: Int, fps _: Int) async throws(CaptureError) {}
        func requestNextKeyframe() async {}
        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool { false }
        func invalidate() async {}
    }

    private struct SilentInjector: HIDEventInjector {
        func inject(_: InjectedHIDAction) throws(InputEngineError) {}
    }

    private struct AlwaysTrusted: AccessibilityPermissionChecking {
        func isAccessibilityTrusted() -> Bool { true }
    }

    private struct NeverLocked: InputSessionSecurityChecking {
        func isScreenLocked() -> Bool { false }
        func isSecureEventInputEnabled() -> Bool { false }
    }

    private func makeStillBuffer() throws -> CapturedPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        return try CapturedPixelBuffer(#require(buffer))
    }

    private func makeStillGeometry(width: UInt32) throws -> CapturedWindowFrameGeometry {
        let rect = try SurfaceRect(x: 0, y: 0, width: Double(width), height: 400)
        return try CapturedWindowFrameGeometry(
            windowFrameGlobalPoints: rect,
            contentInWindowPoints: rect,
            contentInVideoPixels: rect,
            videoSize: ViewportPixels(width: width, height: 400)
        )
    }

    private func makeStillWindowEntry() throws -> AdvertisedWindowEntry {
        try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 7, ownerPID: 500, catalogRevision: 1),
                title: "Notes",
                applicationName: "Notes",
                bundleID: "com.apple.Notes",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 400),
            scaleFactor: 2
        )
    }
#endif
