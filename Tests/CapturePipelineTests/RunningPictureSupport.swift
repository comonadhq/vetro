#if os(macOS)
    import CoreProtocol
    import Foundation
    import InputEngine
    import RateControl
    import Synchronization
    @testable import CapturePipeline

    final class RunningPictureRig: Sendable {
        let source = RunningPictureSource()
        let hiddenProcess = HiddenProcess()
        let coordinator: CaptureSessionCoordinator
        let ownerID = UUID()
        let failures = Mutex<[CaptureError]>([])

        init() {
            coordinator = CaptureSessionCoordinator(captureSource: source, hiddenProcess: hiddenProcess) { _ in
                IdlePictureEncoder()
            }
        }

        func start(displayID: UInt32 = 1) async throws -> UUID {
            let streamID = UUID()
            _ = try await coordinator.start(ownerID: ownerID, streamID: streamID, displayID: displayID) { _ in }
            return streamID
        }

        func startWindow() async throws {
            let inputEngine = InputEngine(
                injector: QuietMac(),
                permissionChecker: QuietMac(),
                sessionSecurityChecker: QuietMac()
            )
            await inputEngine.activateSession(ownerID, inputEnabled: true)
            let entry = try RunningPictureSource.window(1, of: 500)
            let request = WindowSurfaceStartRequest(ownerID: ownerID, entry: entry, callbacks: WindowSurfaceCallbacks(
                onWindowInactive: { _, _ in },
                onWindowGeometryChanged: { _, _, _ in }
            ))
            _ = try await coordinator.startWindowSurface(request, inputEngine: inputEngine) { _ in }
        }

        func choose(isShown: Bool) async {
            await coordinator.setShowsCursor(isShown) { [weak self] error in
                self?.failures.withLock { $0.append(error) }
            }
        }

        func letOthersRun() async {
            for _ in 0 ..< 200 {
                await Task.yield()
                _ = await coordinator.isCapturing
            }
        }

        func settle() async {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private struct QuietMac: HIDEventInjector, AccessibilityPermissionChecking, InputSessionSecurityChecking {
        func inject(_: InjectedHIDAction) throws(InputEngineError) {}
        func isAccessibilityTrusted() -> Bool { true }
        func isScreenLocked() -> Bool { false }
        func isSecureEventInputEnabled() -> Bool { false }
    }

    private struct IdlePictureEncoder: VideoFrameEncoder {
        func encodeFrame(
            pixelBuffer _: CapturedPixelBuffer,
            presentationTimestampUs _: UInt64,
            forceKeyframe _: Bool
        ) async throws(CaptureError) -> VideoFramePacket {
            throw .encoderInvalidated
        }

        func updateRate(bitrateBps _: Int, fps _: Int) async throws(CaptureError) {}
        func requestNextKeyframe() async {}
        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool { false }
        func invalidate() async {}
    }

    actor RunningPictureGate {
        private var holdsNewCalls = false
        private var held: [CheckedContinuation<Void, Never>] = []
        private var entered: CheckedContinuation<Void, Never>?

        func close() { holdsNewCalls = true }
        func passNewCalls() { holdsNewCalls = false }

        func open() {
            holdsNewCalls = false
            held.forEach { $0.resume() }
            held = []
        }

        func waitUntilEntered() async {
            if held.isEmpty {
                await withCheckedContinuation { entered = $0 }
            }
        }

        func pass() async {
            guard holdsNewCalls else {
                return
            }
            await withCheckedContinuation { continuation in
                held.append(continuation)
                entered?.resume()
                entered = nil
            }
        }
    }

    actor RunningPictureSource: DisplayCaptureSource, WindowCaptureSource {
        let startGate = RunningPictureGate()
        let updateGate = RunningPictureGate()
        private(set) var starts: [VideoEncoderConfiguration] = []
        private(set) var windowStarts: [VideoEncoderConfiguration] = []
        private(set) var updates: [VideoEncoderConfiguration] = []
        private(set) var updatedStreams: [UUID] = []
        private var isRefusing = false
        private var onInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?

        func refuseNextUpdate() { isRefusing = true }
        func endLastStream() { onInactive?(.systemInactive) }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            [1, 2].map { DisplayDescriptor(id: $0, name: "Display", width: 640, height: 360, scaleFactor: 2) }
        }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            starts.append(configuration)
            await startGate.pass()
        }

        func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
            onInactive: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            self.onInactive = onInactive
            try await startCapture(
                streamID: streamID,
                displayID: displayID,
                configuration: configuration,
                onFrame: onFrame
            )
        }

        func updateCapture(streamID: UUID, configuration: VideoEncoderConfiguration) async throws(CaptureError) {
            updates.append(configuration)
            updatedStreams.append(streamID)
            let isRefused = isRefusing
            isRefusing = false
            await updateGate.pass()
            if isRefused {
                throw .streamFailed("refused")
            }
        }

        func listWindows(catalogRevision _: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
            do {
                return try [Self.window(1, of: 500), Self.window(2, of: 501)]
            } catch {
                throw .protocolViolation(error)
            }
        }

        func startWindowCapture(
            streamID _: UUID,
            identity _: WindowIdentity,
            configuration: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive _: @escaping @Sendable () -> Void
        ) async throws(CaptureError) {
            windowStarts.append(configuration)
        }

        func stopCapture(streamID _: UUID?) async {}

        static func window(_ windowID: UInt32, of processID: Int32) throws(ProtocolError) -> AdvertisedWindowEntry {
            try AdvertisedWindowEntry(
                descriptor: WindowDescriptor(
                    identity: WindowIdentity(windowID: windowID, ownerPID: processID, catalogRevision: 1),
                    title: "Window",
                    applicationName: "App",
                    bundleID: nil,
                    availability: .visible
                ),
                windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 400, height: 300),
                scaleFactor: 2
            )
        }
    }
#endif
