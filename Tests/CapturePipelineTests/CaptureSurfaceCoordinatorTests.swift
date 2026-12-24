#if os(macOS)
    import CoreGraphics
    import CoreProtocol
    import CoreVideo
    import Foundation
    import InputEngine
    import RateControl
    import ScreenCaptureKit
    import Synchronization
    import Testing
    @testable import CapturePipeline

    private final class StubSurfaceInjector: HIDEventInjector, @unchecked Sendable {
        private let actions = Mutex<[InjectedHIDAction]>([])

        func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
            actions.withLock { $0.append(action) }
        }
    }

    private struct TrustedAccess: AccessibilityPermissionChecking {
        func isAccessibilityTrusted() -> Bool { true }
    }

    private struct UnlockedSurfaceSecurityChecker: InputSessionSecurityChecking {
        func isScreenLocked() -> Bool { false }
        func isSecureEventInputEnabled() -> Bool { false }
    }

    private func makeSurfaceInputEngine() -> InputEngine {
        InputEngine(
            injector: StubSurfaceInjector(),
            permissionChecker: TrustedAccess(),
            sessionSecurityChecker: UnlockedSurfaceSecurityChecker()
        )
    }

    private actor FakeSurfaceCaptureSource: DisplayCaptureSource, WindowCaptureSource {
        var displays: [DisplayDescriptor]
        var windows: [AdvertisedWindowEntry]
        private var displayFrameHandler: (@Sendable (CapturedPixelBuffer, UInt64) -> Void)?
        private var windowFrameHandler: (@Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void)?
        private var windowInactiveHandlers: [UUID: @Sendable () -> Void] = [:]
        private(set) var lastWindowStreamID: UUID?
        private var pausedFailDisplayID: UInt32?
        private var startEnteredContinuation: CheckedContinuation<Void, Never>?
        private var startResumeContinuation: CheckedContinuation<Void, Never>?

        func armPausedFailure(forDisplayID displayID: UInt32) {
            pausedFailDisplayID = displayID
        }

        func waitForPausedStartEntry() async {
            await withCheckedContinuation { continuation in
                startEnteredContinuation = continuation
            }
        }

        func resumePausedStart() {
            startResumeContinuation?.resume()
            startResumeContinuation = nil
        }

        init(displays: [DisplayDescriptor], windows: [AdvertisedWindowEntry] = []) {
            self.displays = displays
            self.windows = windows
        }

        func setDisplays(_ updated: [DisplayDescriptor]) {
            displays = updated
        }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            displays
        }

        func startCapture(
            streamID _: UUID,
            displayID: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            if pausedFailDisplayID == displayID {
                pausedFailDisplayID = nil
                startEnteredContinuation?.resume()
                startEnteredContinuation = nil
                await withCheckedContinuation { continuation in
                    startResumeContinuation = continuation
                }
                throw .streamFailed("superseded display failed")
            }
            guard displays.contains(where: { $0.id == displayID }) else { throw .displayNotFound(displayID) }
            displayFrameHandler = onFrame
        }

        func stopCapture(streamID _: UUID?) async {
            displayFrameHandler = nil
            windowFrameHandler = nil
        }

        func listWindows(catalogRevision _: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
            windows
        }

        func startWindowCapture(
            streamID: UUID,
            identity: WindowIdentity,
            configuration _: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive: @escaping @Sendable () -> Void
        ) async throws(CaptureError) {
            guard windows.contains(where: { $0.descriptor.identity == identity }) else {
                throw .windowNotFound(identity.windowID)
            }
            lastWindowStreamID = streamID
            windowFrameHandler = onFrame
            windowInactiveHandlers[streamID] = onInactive
        }

        func emitDisplayFrame(_ buffer: CapturedPixelBuffer, timestampUs: UInt64) {
            displayFrameHandler?(buffer, timestampUs)
        }

        func emitWindowFrame(
            _ buffer: CapturedPixelBuffer,
            timestampUs: UInt64,
            geometry: CapturedWindowFrameGeometry?
        ) {
            windowFrameHandler?(buffer, timestampUs, geometry)
        }

        func fireInactive(streamID: UUID) {
            windowInactiveHandlers[streamID]?()
        }
    }

    private actor FastStubEncoder: VideoFrameEncoder {
        private var sequence: UInt64 = 0
        private var forceNext = true

        func encodeFrame(
            pixelBuffer _: CapturedPixelBuffer,
            presentationTimestampUs: UInt64,
            forceKeyframe: Bool
        ) async throws(CaptureError) -> VideoFramePacket {
            let isKey = forceKeyframe || forceNext
            forceNext = false
            let current = sequence
            sequence += 1
            do {
                return try VideoFramePacket(
                    sequence: current,
                    timestampUs: presentationTimestampUs,
                    codec: .hevc,
                    isKeyframe: isKey,
                    width: 640,
                    height: 360,
                    payload: Data([0x00, 0x00, 0x00, 0x01, 0x40])
                )
            } catch {
                throw .protocolViolation(error)
            }
        }

        func updateRate(bitrateBps _: Int, fps _: Int) async throws(CaptureError) {}
        func requestNextKeyframe() async {
            forceNext = true
        }

        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
            false
        }

        func invalidate() async {}
    }

    @Suite("CaptureSurfaceCoordinator SurfaceToken, Failure Isolation, and Focus Window Tests")
    struct CaptureSurfaceCoordinatorTests {
        @Test("Display switch releases held input and tags frames [control:vd-capture-surface]")
        func displaySwitchReleasesHeldInputAndTagsFrames() async throws {
            let d1 = DisplayDescriptor(id: 1, name: "Main", width: 640, height: 360, scaleFactor: 2)
            let d2 = DisplayDescriptor(id: 2, name: "Side", width: 640, height: 360, scaleFactor: 1)
            let source = FakeSurfaceCaptureSource(displays: [d1, d2])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in FastStubEncoder() }
            )
            let inputEngine = makeSurfaceInputEngine()
            let sessionID = UUID()
            let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
            await inputEngine.activateSession(sessionID, inputEnabled: true)

            let packets = Mutex<[VideoFramePacket]>([])
            let bounds = DisplayBounds(originX: 0, originY: 0, width: 1000, height: 500)
            let req1 = DisplaySurfaceStartRequest(ownerID: sessionID, displayID: 1, boundsResolver: { _ in bounds })
            let receipt1 = try await coordinator.startDisplaySurface(req1, inputEngine: inputEngine) { packet in
                packets.withLock { $0.append(packet) }
            }
            #expect(receipt1.token.revision == 1)

            let keyDown = try SurfaceInput(
                surfaceRevision: 1,
                event: .key(scancode: 4, isDown: true, modifiers: [.shift])
            )
            try await inputEngine.handleSurfaceInput(keyDown, sessionID: sessionID, sessionPhase: phase)
            #expect(await inputEngine.hasHeldInputs)

            await source.setDisplays([d1])
            let reqMissing = DisplaySurfaceStartRequest(
                ownerID: sessionID,
                displayID: 2,
                boundsResolver: { _ in bounds }
            )
            await #expect(throws: CaptureError.displayNotFound(2)) {
                _ = try await coordinator.startDisplaySurface(reqMissing, inputEngine: inputEngine) { _ in }
            }
            #expect(await inputEngine.hasHeldInputs == false)
            #expect(await inputEngine.currentSurfaceState == .unavailable)

            let receipt2 = try await coordinator.startDisplaySurface(req1, inputEngine: inputEngine) { packet in
                packets.withLock { $0.append(packet) }
            }
            #expect(receipt2.token.revision == 3)
            try await source.emitDisplayFrame(makeTinyBuffer(), timestampUs: 1000)
            try await waitUntil { packets.withLock { !$0.isEmpty } }
            #expect(packets.withLock { $0.last?.surfaceRevision } == 3)
        }

        @Test("Missing display bounds fails closed instead of fabricating default bounds [control:vd-failed-switch]")
        func missingDisplayBoundsFailsClosed() async {
            let d1 = DisplayDescriptor(id: 9, name: "Ghost", width: 640, height: 360, scaleFactor: 1)
            let source = FakeSurfaceCaptureSource(displays: [d1])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in FastStubEncoder() }
            )
            let inputEngine = makeSurfaceInputEngine()
            let sessionID = UUID()
            await inputEngine.activateSession(sessionID, inputEnabled: true)

            let req = DisplaySurfaceStartRequest(ownerID: sessionID, displayID: 9, boundsResolver: { _ in nil })
            await #expect(throws: CaptureError.displayNotFound(9)) {
                _ = try await coordinator.startDisplaySurface(req, inputEngine: inputEngine) { _ in }
            }
            #expect(await inputEngine.currentSurfaceState == .unavailable)
            #expect(await coordinator.isCapturing == false)
        }

        @Test(
            "Focus Window emits geometry updates and fences superseded inactive callbacks [control:vd-window-capture]"
        )
        func focusWindowGeometryAndSupersededInactiveFencing() async throws {
            let entryA = try makeWindowEntry(
                id: WindowIdentity(windowID: 101, ownerPID: 500, catalogRevision: 1),
                title: "Window A"
            )
            let entryB = try makeWindowEntry(
                id: WindowIdentity(windowID: 102, ownerPID: 500, catalogRevision: 1),
                title: "Window B"
            )
            let source = FakeSurfaceCaptureSource(displays: [], windows: [entryA, entryB])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in FastStubEncoder() }
            )
            let inputEngine = makeSurfaceInputEngine()
            let sessionID = UUID()
            await inputEngine.activateSession(sessionID, inputEnabled: true)

            let inactiveStreams = Mutex<[UUID]>([])
            let geometryUpdates = Mutex<[CapturedWindowFrameGeometry]>([])
            let callbacks = WindowSurfaceCallbacks(
                onWindowInactive: { _, streamID in inactiveStreams.withLock { $0.append(streamID) } },
                onWindowGeometryChanged: { _, _, geom in geometryUpdates.withLock { $0.append(geom) } }
            )

            let receiptA = try await coordinator.startWindowSurface(
                WindowSurfaceStartRequest(ownerID: sessionID, entry: entryA, callbacks: callbacks),
                inputEngine: inputEngine
            ) { _ in }
            let streamA = try #require(await source.lastWindowStreamID)

            let receiptB = try await coordinator.startWindowSurface(
                WindowSurfaceStartRequest(ownerID: sessionID, entry: entryB, callbacks: callbacks),
                inputEngine: inputEngine
            ) { _ in }
            let streamB = try #require(await source.lastWindowStreamID)
            #expect(receiptB.token.revision > receiptA.token.revision)

            await source.fireInactive(streamID: streamA)

            let initial = try CapturedWindowFrameGeometry(
                windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
                contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 400),
                contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1280, height: 800),
                videoSize: ViewportPixels(width: 1280, height: 800)
            )
            try await source.emitWindowFrame(makeTinyBuffer(), timestampUs: 1000, geometry: initial)
            try await waitUntil { await coordinator.encodedFrameCount == 1 }
            #expect(await inputEngine.activeSurfaceToken == receiptB.token)

            let resized = try CapturedWindowFrameGeometry(
                windowFrameGlobalPoints: SurfaceRect(x: 200, y: 150, width: 900, height: 700),
                contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 900, height: 700),
                contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1800, height: 1400),
                videoSize: ViewportPixels(width: 1800, height: 1400)
            )
            try await source.emitWindowFrame(makeTinyBuffer(), timestampUs: 2000, geometry: resized)
            await source.fireInactive(streamID: streamB)
            try await waitUntil { geometryUpdates.withLock { !$0.isEmpty } }
            try await waitUntil { inactiveStreams.withLock { $0.contains(streamB) } }
            #expect(geometryUpdates.withLock { $0 } == [resized])
            #expect(inactiveStreams.withLock { $0 } == [streamB])
        }

        @Test("ScreenCaptureKit geometry scales contentRect by scaleFactor only and requires complete status")
        func screenCaptureWindowGeometryUsesScaleFactorOnly() throws {
            let contentRect = CGRect(x: 0, y: 40, width: 640, height: 320)
            let screenRect = CGRect(x: 100, y: 120, width: 1280, height: 640)
            let completeAttachments: [SCStreamFrameInfo: Any] = [
                .status: NSNumber(value: SCFrameStatus.complete.rawValue),
                .contentRect: contentRect.dictionaryRepresentation as NSDictionary,
                .screenRect: screenRect.dictionaryRepresentation as NSDictionary,
                .contentScale: NSNumber(value: 0.5),
                .scaleFactor: NSNumber(value: 2.0)
            ]
            let extracted = try #require(ScreenCaptureKitSource.extractWindowGeometry(
                attachments: completeAttachments,
                pixelWidth: 1280,
                pixelHeight: 800,
                fallbackWindowFrame: screenRect
            ))
            let expectedVideo = try SurfaceRect(x: 0, y: 80, width: 1280, height: 640)
            let expectedGlobal = try SurfaceRect(x: 100, y: 120, width: 1280, height: 640)
            #expect(extracted.contentInVideoPixels == expectedVideo)
            #expect(extracted.windowFrameGlobalPoints == expectedGlobal)

            var idleAttachments = completeAttachments
            idleAttachments[.status] = NSNumber(value: SCFrameStatus.idle.rawValue)
            #expect(ScreenCaptureKitSource.extractWindowGeometry(
                attachments: idleAttachments,
                pixelWidth: 1280,
                pixelHeight: 800,
                fallbackWindowFrame: screenRect
            ) == nil)

            var missingContent = completeAttachments
            missingContent.removeValue(forKey: .contentRect)
            #expect(ScreenCaptureKitSource.extractWindowGeometry(
                attachments: missingContent,
                pixelWidth: 1280,
                pixelHeight: 800,
                fallbackWindowFrame: screenRect
            ) == nil)

            var missingScale = completeAttachments
            missingScale.removeValue(forKey: .scaleFactor)
            #expect(ScreenCaptureKitSource.extractWindowGeometry(
                attachments: missingScale,
                pixelWidth: 1280,
                pixelHeight: 800,
                fallbackWindowFrame: screenRect
            ) == nil)
        }

        @Test("Focus Window keeps input closed until first complete frame geometry")
        func focusWindowKeepsInputClosedUntilFirstCompleteFrameGeometry() async throws {
            let entry = try makeWindowEntry(
                id: WindowIdentity(windowID: 201, ownerPID: 500, catalogRevision: 1),
                title: "Padded Window"
            )
            let source = FakeSurfaceCaptureSource(displays: [], windows: [entry])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in FastStubEncoder() }
            )
            let inputEngine = makeSurfaceInputEngine()
            let sessionID = UUID()
            await inputEngine.activateSession(sessionID, inputEnabled: true)
            let callbacks = WindowSurfaceCallbacks(
                onWindowInactive: { _, _ in },
                onWindowGeometryChanged: { _, _, _ in }
            )
            let packets = Mutex<[VideoFramePacket]>([])
            let receipt = try await coordinator.startWindowSurface(
                WindowSurfaceStartRequest(ownerID: sessionID, entry: entry, callbacks: callbacks),
                inputEngine: inputEngine
            ) { packet in packets.withLock { $0.append(packet) } }

            #expect(await inputEngine.currentSurfaceState == .changing(receipt.token))
            let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 0)
            let earlyTap = try SurfaceInput(
                surfaceRevision: receipt.token.revision,
                event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)
            )
            await #expect(throws: InputEngineError.surfaceUnavailable) {
                try await inputEngine.handleSurfaceInput(earlyTap, sessionID: sessionID, sessionPhase: phase)
            }

            try await source.emitWindowFrame(makeTinyBuffer(), timestampUs: 1000, geometry: nil)
            try await waitUntil { await coordinator.droppedFrameCount == 1 }
            #expect(await inputEngine.currentSurfaceState == .changing(receipt.token))
            #expect(packets.withLock { $0 }.isEmpty)

            let padded = try CapturedWindowFrameGeometry(
                windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 320),
                contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 320),
                contentInVideoPixels: SurfaceRect(x: 0, y: 80, width: 1280, height: 640),
                videoSize: ViewportPixels(width: 1280, height: 800)
            )
            try await source.emitWindowFrame(makeTinyBuffer(), timestampUs: 2000, geometry: padded)
            try await waitUntil { await coordinator.encodedFrameCount == 1 }
            #expect(await inputEngine.activeSurfaceToken == receipt.token)
            let resized = try CapturedWindowFrameGeometry(
                windowFrameGlobalPoints: SurfaceRect(x: 160, y: 120, width: 800, height: 480),
                contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 480),
                contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1280, height: 800),
                videoSize: ViewportPixels(width: 1280, height: 800)
            )
            try await source.emitWindowFrame(makeTinyBuffer(), timestampUs: 3000, geometry: resized)
            try await waitUntil { await coordinator.droppedFrameCount == 2 }
            #expect(packets.withLock { $0.map(\.surfaceRevision) } == [receipt.token.revision])
            let paddingTap = try SurfaceInput(
                surfaceRevision: receipt.token.revision,
                event: .pointerMove(normalizedX: 0.5, normalizedY: 0.02)
            )
            await #expect(throws: InputEngineError.pointerOutsideSurface) {
                try await inputEngine.handleSurfaceInput(paddingTap, sessionID: sessionID, sessionPhase: phase)
            }
        }

        @Test("Superseded display start failure does not invalidate newer surface token or stream")
        func supersededDisplayFailurePreservesNewerTokenAndStream() async throws {
            let d1 = DisplayDescriptor(id: 1, name: "Main", width: 640, height: 360, scaleFactor: 1)
            let d2 = DisplayDescriptor(id: 2, name: "Side", width: 640, height: 360, scaleFactor: 1)
            let source = FakeSurfaceCaptureSource(displays: [d1, d2])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in FastStubEncoder() }
            )
            let inputEngine = makeSurfaceInputEngine()
            let sessionID = UUID()
            await inputEngine.activateSession(sessionID, inputEnabled: true)
            let bounds = DisplayBounds(originX: 0, originY: 0, width: 1000, height: 500)

            await source.armPausedFailure(forDisplayID: 1)
            let req1 = DisplaySurfaceStartRequest(ownerID: sessionID, displayID: 1, boundsResolver: { _ in bounds })
            let failedStart = Task {
                try? await coordinator.startDisplaySurface(req1, inputEngine: inputEngine) { _ in }
            }
            await source.waitForPausedStartEntry()

            let req2 = DisplaySurfaceStartRequest(ownerID: sessionID, displayID: 2, boundsResolver: { _ in bounds })
            let receipt2 = try await coordinator.startDisplaySurface(req2, inputEngine: inputEngine) { _ in }
            #expect(await inputEngine.activeSurfaceToken == receipt2.token)

            await source.resumePausedStart()
            _ = await failedStart.value

            #expect(await inputEngine.activeSurfaceToken == receipt2.token)
            #expect(await coordinator.isCapturing == true)
            #expect(await coordinator.activeDisplay?.id == 2)

            await coordinator.stop(ownerID: sessionID, streamID: UUID())
            #expect(await coordinator.isCapturing == true)
            await coordinator.stop(ownerID: sessionID, streamID: receipt2.streamID)
            #expect(await coordinator.isCapturing == false)
        }

        private func makeWindowEntry(id: WindowIdentity, title: String) throws -> AdvertisedWindowEntry {
            let desc = try WindowDescriptor(
                identity: id,
                title: title,
                applicationName: "Terminal",
                bundleID: "com.apple.Terminal",
                availability: .visible
            )
            return try AdvertisedWindowEntry(
                descriptor: desc,
                windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
                scaleFactor: 2
            )
        }

        private func makeTinyBuffer() throws -> CapturedPixelBuffer {
            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &pixelBuffer
            )
            guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
                throw CaptureError.streamFailed("pixel buffer creation failed")
            }
            return CapturedPixelBuffer(buffer)
        }
    }
#endif
