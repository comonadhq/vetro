#if os(macOS)
    import CoreGraphics
    import CoreProtocol
    import Foundation
    import InputEngine
    import RateControl
    import ScreenCaptureKit
    import Synchronization
    import Testing
    @testable import CapturePipeline

    private struct NoOpUserStopInjector: HIDEventInjector, Sendable {
        func inject(_: InjectedHIDAction) throws(InputEngineError) {}
    }

    private struct TrustedUserStopAccess: AccessibilityPermissionChecking {
        func isAccessibilityTrusted() -> Bool { true }
    }

    private struct UnlockedUserStopSecurity: InputSessionSecurityChecking {
        func isScreenLocked() -> Bool { false }
        func isSecureEventInputEnabled() -> Bool { false }
    }

    private actor NoOpUserStopEncoder: VideoFrameEncoder {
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

    private actor UserStopThrowingCaptureSource: DisplayCaptureSource, WindowCaptureSource {
        private let displays: [DisplayDescriptor]
        private let windows: [AdvertisedWindowEntry]
        private let signalCallbackBeforeThrow: Bool
        private let thrownError: CaptureError

        init(
            displays: [DisplayDescriptor],
            windows: [AdvertisedWindowEntry],
            signalCallbackBeforeThrow: Bool = true,
            thrownError: CaptureError = .encoderInvalidated
        ) {
            self.displays = displays
            self.windows = windows
            self.signalCallbackBeforeThrow = signalCallbackBeforeThrow
            self.thrownError = thrownError
        }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] { displays }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            throw thrownError
        }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
            onInactive: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            if signalCallbackBeforeThrow {
                onInactive(.userStopped)
            }
            throw thrownError
        }

        func stopCapture(streamID _: UUID?) async {}

        func listWindows(catalogRevision _: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
            windows
        }

        func startWindowCapture(
            streamID _: UUID,
            identity _: WindowIdentity,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive _: @escaping @Sendable () -> Void
        ) async throws(CaptureError) {
            throw thrownError
        }

        func startWindowCapture(
            streamID _: UUID,
            identity _: WindowIdentity,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactiveWithReason: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            if signalCallbackBeforeThrow {
                onInactiveWithReason(.userStopped)
            }
            throw thrownError
        }
    }

    private actor SlowStopCaptureSource: DisplayCaptureSource, WindowCaptureSource {
        private let displays: [DisplayDescriptor]
        private var onInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?
        private var pendingStop: CheckedContinuation<Void, Never>?
        private var isStopFree = false
        private(set) var hasEndedAStop = false

        init(displays: [DisplayDescriptor]) {
            self.displays = displays
        }

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] { displays }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {}

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
            onInactive: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            self.onInactive = onInactive
        }

        func listWindows(catalogRevision _: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] { [] }

        func startWindowCapture(
            streamID _: UUID,
            identity _: WindowIdentity,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive _: @escaping @Sendable () -> Void
        ) async throws(CaptureError) {}

        func startWindowCapture(
            streamID _: UUID,
            identity _: WindowIdentity,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactiveWithReason: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            onInactive = onInactiveWithReason
        }

        func stopCapture(streamID _: UUID?) async {
            if !isStopFree {
                await withCheckedContinuation { pendingStop = $0 }
            }
            hasEndedAStop = true
        }

        func stopByTheUser() {
            onInactive?(.userStopped)
        }

        func letStopEnd() {
            isStopFree = true
            pendingStop?.resume()
            pendingStop = nil
        }
    }

    @Suite("CapturePipeline User-Stop Startup Error Propagation (S10)")
    struct CaptureUserStopPropagationTests {
        @Test("ScreenCaptureKitSource.mapError maps SCStreamError.userStopped to .userStopped")
        func mapErrorMapsSCStreamUserStopped() {
            let userStopped = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userStopped.rawValue)
            let userDeclined = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
            #expect(ScreenCaptureKitSource.mapError(userStopped) == .userStopped)
            #expect(ScreenCaptureKitSource.mapError(userDeclined) == .screenRecordingPermissionDenied)
        }

        @Test("Display start propagates .userStopped when source signals user stop then throws")
        func displayStartPropagatesUserStoppedOnThrowAfterSignal() async {
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
            let source = UserStopThrowingCaptureSource(displays: [display], windows: [])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in NoOpUserStopEncoder() }
            )
            let ownerID = UUID()

            do {
                _ = try await coordinator.start(
                    ownerID: ownerID,
                    displayID: 1,
                    onEncodedPacket: { _ in }
                )
                Issue.record("Expected CaptureError.userStopped")
            } catch {
                #expect(error == .userStopped)
            }
            #expect(await coordinator.requestKeyframe(ownerID: ownerID) == .inactiveUserStopped)
        }

        @Test("Window start propagates .userStopped when source signals user stop then throws")
        func windowStartPropagatesUserStoppedOnThrowAfterSignal() async throws {
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
            let identity = try WindowIdentity(windowID: 77, ownerPID: 42, catalogRevision: 1)
            let entry = try AdvertisedWindowEntry(
                descriptor: WindowDescriptor(
                    identity: identity,
                    title: "Editor",
                    applicationName: "Editor",
                    bundleID: "com.example.Editor",
                    availability: .visible
                ),
                windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 600),
                scaleFactor: 2
            )
            let source = UserStopThrowingCaptureSource(displays: [display], windows: [entry])
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in NoOpUserStopEncoder() }
            )
            let inputEngine = InputEngine(
                injector: NoOpUserStopInjector(),
                permissionChecker: TrustedUserStopAccess(),
                sessionSecurityChecker: UnlockedUserStopSecurity()
            )
            let ownerID = UUID()
            await inputEngine.activateSession(ownerID, inputEnabled: true)
            let request = WindowSurfaceStartRequest(
                ownerID: ownerID,
                streamID: UUID(),
                entry: entry,
                codec: .hevc,
                profile: .localNetwork,
                callbacks: WindowSurfaceCallbacks(
                    onWindowInactive: { _, _ in },
                    onWindowGeometryChanged: { _, _, _ in }
                )
            )

            do {
                _ = try await coordinator.startWindowSurface(
                    request,
                    inputEngine: inputEngine,
                    onEncodedPacket: { _ in }
                )
                Issue.record("Expected CaptureError.userStopped")
            } catch {
                #expect(error == .userStopped)
            }
            #expect(await coordinator.requestKeyframe(ownerID: ownerID) == .inactiveUserStopped)
        }

        @Test(
            "A stop reaches the Host before the slow end of the capture [control:capture-user-stop-first]",
            arguments: [false, true]
        )
        func stopReachesTheHostFirst(sharesOneWindow: Bool) async throws {
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
            let source = SlowStopCaptureSource(displays: [display])
            let coordinator = CaptureSessionCoordinator(captureSource: source) { _ in NoOpUserStopEncoder() }
            let ownerID = UUID()
            let reported = Mutex<DisplayStreamInactiveReason?>(nil)
            let report: @Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void = { _, _, reason in
                reported.withLock { $0 = reason }
            }
            if sharesOneWindow {
                try await startWindow(on: coordinator, ownerID: ownerID, report: report)
            } else {
                _ = try await coordinator.start(
                    ownerID: ownerID,
                    displayID: 1,
                    onInactive: report,
                    onEncodedPacket: { _ in }
                )
            }

            await source.stopByTheUser()
            let deadline = ContinuousClock.now + .seconds(2)
            while reported.withLock({ $0 }) == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }

            #expect(reported.withLock { $0 } == .userStopped)
            #expect(await source.hasEndedAStop == false)
            await source.letStopEnd()
        }

        private func startWindow(
            on coordinator: CaptureSessionCoordinator,
            ownerID: UUID,
            report: @escaping @Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void
        ) async throws {
            let inputEngine = InputEngine(
                injector: NoOpUserStopInjector(),
                permissionChecker: TrustedUserStopAccess(),
                sessionSecurityChecker: UnlockedUserStopSecurity()
            )
            await inputEngine.activateSession(ownerID, inputEnabled: true)
            let entry = try AdvertisedWindowEntry(
                descriptor: WindowDescriptor(
                    identity: WindowIdentity(windowID: 77, ownerPID: 42, catalogRevision: 1),
                    title: "Editor",
                    applicationName: "Editor",
                    bundleID: "com.example.Editor",
                    availability: .visible
                ),
                windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 600),
                scaleFactor: 2
            )
            _ = try await coordinator.startWindowSurface(
                WindowSurfaceStartRequest(
                    ownerID: ownerID,
                    streamID: UUID(),
                    entry: entry,
                    codec: .hevc,
                    profile: .localNetwork,
                    callbacks: WindowSurfaceCallbacks(
                        onWindowInactive: { _, _ in },
                        onWindowInactiveWithReason: report,
                        onWindowGeometryChanged: { _, _, _ in }
                    )
                ),
                inputEngine: inputEngine,
                onEncodedPacket: { _ in }
            )
        }

        @Test("Display start records .inactiveUserStopped on direct .userStopped throw without callback")
        func displayStartDirectUserStoppedWithoutCallback() async {
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
            let source = UserStopThrowingCaptureSource(
                displays: [display],
                windows: [],
                signalCallbackBeforeThrow: false,
                thrownError: .userStopped
            )
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in NoOpUserStopEncoder() }
            )
            let ownerID = UUID()

            do {
                _ = try await coordinator.start(ownerID: ownerID, displayID: 1, onEncodedPacket: { _ in })
                Issue.record("Expected CaptureError.userStopped")
            } catch {
                #expect(error == .userStopped)
            }
            #expect(await coordinator.requestKeyframe(ownerID: ownerID) == .inactiveUserStopped)
        }

        @Test("Window start records .inactiveUserStopped on direct .userStopped throw without callback")
        func windowStartDirectUserStoppedWithoutCallback() async throws {
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
            let identity = try WindowIdentity(windowID: 78, ownerPID: 42, catalogRevision: 1)
            let entry = try AdvertisedWindowEntry(
                descriptor: WindowDescriptor(
                    identity: identity,
                    title: "Terminal",
                    applicationName: "Terminal",
                    bundleID: "com.apple.Terminal",
                    availability: .visible
                ),
                windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 600),
                scaleFactor: 2
            )
            let source = UserStopThrowingCaptureSource(
                displays: [display],
                windows: [entry],
                signalCallbackBeforeThrow: false,
                thrownError: .userStopped
            )
            let coordinator = CaptureSessionCoordinator(
                captureSource: source,
                encoderFactory: { _ in NoOpUserStopEncoder() }
            )
            let inputEngine = InputEngine(
                injector: NoOpUserStopInjector(),
                permissionChecker: TrustedUserStopAccess(),
                sessionSecurityChecker: UnlockedUserStopSecurity()
            )
            let ownerID = UUID()
            await inputEngine.activateSession(ownerID, inputEnabled: true)
            let request = WindowSurfaceStartRequest(
                ownerID: ownerID,
                streamID: UUID(),
                entry: entry,
                codec: .hevc,
                profile: .localNetwork,
                callbacks: WindowSurfaceCallbacks(
                    onWindowInactive: { _, _ in },
                    onWindowGeometryChanged: { _, _, _ in }
                )
            )

            do {
                _ = try await coordinator.startWindowSurface(
                    request,
                    inputEngine: inputEngine,
                    onEncodedPacket: { _ in }
                )
                Issue.record("Expected CaptureError.userStopped")
            } catch {
                #expect(error == .userStopped)
            }
            #expect(await coordinator.requestKeyframe(ownerID: ownerID) == .inactiveUserStopped)
        }
    }
#endif
