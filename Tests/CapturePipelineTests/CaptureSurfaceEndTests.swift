#if os(macOS)
    import CoreProtocol
    import Foundation
    import InputEngine
    import Synchronization
    import Testing
    @testable import CapturePipeline

    @Suite("Each End of a Capture Names Its Surface", .timeLimit(.minutes(1)))
    struct CaptureSurfaceEndTests {
        enum End: CaseIterable, Sendable {
            case stop
            case newDisplay
            case newWindow
            case newWindowSize
            case lostDisplay
            case stopByAPerson
            case failedStart

            var calls: [String] {
                switch self {
                case .stop: ["start", "end 1", "stop"]
                case .newDisplay, .newWindow: ["start", "end 1", "stop", "start"]
                case .newWindowSize: ["start", "end 1"]
                case .lostDisplay, .stopByAPerson: ["start", "end 1", "stop"]
                case .failedStart: ["start", "end 1", "stop", "start", "end 2", "stop"]
                }
            }
        }

        @Test(
            "The queue learns the last surface before the capture stops [control:host-surface-end]",
            arguments: End.allCases
        )
        func eachEndNamesItsSurface(end: End) async throws {
            let log = CallLog()
            let source = LoggingCaptureSource(log: log)
            let coordinator = CaptureSessionCoordinator(captureSource: source) { _ in SilentEncoder() }
            let ownerID = UUID()
            await coordinator.setSurfaceEndHandler { owner, revision in
                await Task.yield()
                log.add(owner == ownerID ? "end \(revision)" : "end of another owner")
            }
            _ = try await coordinator.start(ownerID: ownerID, displayID: 1, surfaceRevision: 1) { _ in }

            switch end {
            case .stop:
                await coordinator.stop(ownerID: ownerID)
            case .newDisplay:
                _ = try await coordinator.start(ownerID: ownerID, displayID: 1, surfaceRevision: 2) { _ in }
            case .newWindow:
                try await startWindow(on: coordinator, ownerID: ownerID)
            case .newWindowSize:
                #expect(await coordinator.updateSurfaceRevision(2, ownerID: ownerID))
            case .lostDisplay:
                await source.endStream(reason: .systemInactive)
            case .stopByAPerson:
                await source.endStream(reason: .userStopped)
            case .failedStart:
                await source.failNextStart()
                await #expect(throws: CaptureError.self) {
                    _ = try await coordinator.start(ownerID: ownerID, displayID: 1, surfaceRevision: 2) { _ in }
                }
            }

            try await waitUntil { log.entries.count >= end.calls.count }
            #expect(log.entries == end.calls)
        }

        private func startWindow(on coordinator: CaptureSessionCoordinator, ownerID: UUID) async throws {
            let inputEngine = InputEngine(
                injector: NoInput(),
                permissionChecker: Trusted(),
                sessionSecurityChecker: Unlocked()
            )
            await inputEngine.activateSession(ownerID, inputEnabled: true)
            let callbacks = WindowSurfaceCallbacks(
                onWindowInactive: { _, _ in },
                onWindowGeometryChanged: { _, _, _ in }
            )
            let entry = try AdvertisedWindowEntry(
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
            _ = try await coordinator.startWindowSurface(
                WindowSurfaceStartRequest(ownerID: ownerID, entry: entry, callbacks: callbacks),
                inputEngine: inputEngine
            ) { _ in }
        }
    }

    private final class CallLog: Sendable {
        private let calls = Mutex<[String]>([])

        var entries: [String] {
            calls.withLock(\.self)
        }

        func add(_ entry: String) {
            calls.withLock { $0.append(entry) }
        }
    }

    private actor LoggingCaptureSource: DisplayCaptureSource, WindowCaptureSource {
        private let log: CallLog
        private var isFailing = false
        private var onInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?

        init(log: CallLog) {
            self.log = log
        }

        func failNextStart() { isFailing = true }
        func endStream(reason: DisplayStreamInactiveReason) { onInactive?(reason) }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            [DisplayDescriptor(id: 1, name: "Main", width: 640, height: 360, scaleFactor: 2)]
        }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            log.add("start")
            if isFailing {
                isFailing = false
                throw .streamFailed("scripted failure")
            }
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

        func stopCapture(streamID _: UUID?) async {
            log.add("stop")
        }

        func listWindows(catalogRevision _: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
            []
        }

        func startWindowCapture(
            streamID _: UUID,
            identity _: WindowIdentity,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive _: @escaping @Sendable () -> Void
        ) async throws(CaptureError) {
            log.add("start")
        }
    }

    private struct SilentEncoder: VideoFrameEncoder {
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

    private struct NoInput: HIDEventInjector {
        func inject(_: InjectedHIDAction) throws(InputEngineError) {}
    }

    private struct Trusted: AccessibilityPermissionChecking {
        func isAccessibilityTrusted() -> Bool { true }
    }

    private struct Unlocked: InputSessionSecurityChecking {
        func isScreenLocked() -> Bool { false }
        func isSecureEventInputEnabled() -> Bool { false }
    }
#endif
