#if os(macOS)
    import CoreProtocol
    import Foundation
    import InputEngine
    import Synchronization
    import Testing
    @testable import CapturePipeline

    @Suite("Vetro Display Pixel Tests")
    struct VetroDisplayPixelTests {
        @Test(
            "The Vetro Display goes out at its pixels, a Mac display at its points [control:device-display-pixels]",
            arguments: [(true, 1920, 1028), (false, 960, 514)]
        )
        func vetroDisplayKeepsItsPixels(isVirtual: Bool, width: Int, height: Int) async throws {
            let display = DisplayDescriptor(id: 9, name: "Vetro Display", width: 960, height: 514, scaleFactor: 2)
            let sizes = Mutex<[[Int]]>([])
            let coordinator = CaptureSessionCoordinator(
                captureSource: OneDisplaySource(display: display),
                encoderFactory: { config in
                    sizes.withLock { $0.append([config.width, config.height]) }
                    return SilentEncoder()
                }
            )
            let inputEngine = InputEngine(
                injector: SilentMac(),
                permissionChecker: SilentMac(),
                sessionSecurityChecker: SilentMac()
            )
            let sessionID = UUID()
            await inputEngine.activateSession(sessionID, inputEnabled: true)

            let request = DisplaySurfaceStartRequest(
                ownerID: sessionID,
                displayID: 9,
                isVirtual: isVirtual,
                boundsResolver: { _ in DisplayBounds(originX: 0, originY: 0, width: 960, height: 514) }
            )
            let receipt = try await coordinator.startDisplaySurface(request, inputEngine: inputEngine) { _ in }

            #expect(sizes.withLock { $0 } == [[width, height]])
            guard case let .display(info) = receipt.surface else {
                Issue.record("Expected a display")
                return
            }
            #expect(info.width == 960)
            #expect(info.height == 514)
        }
    }

    private struct OneDisplaySource: DisplayCaptureSource {
        let display: DisplayDescriptor

        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            [display]
        }

        func startCapture(
            streamID _: UUID,
            displayID _: UInt32,
            configuration _: VideoEncoderConfiguration,
            onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {}

        func stopCapture(streamID _: UUID?) async {}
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

        func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
            false
        }

        func invalidate() async {}
    }

    private struct SilentMac: HIDEventInjector, AccessibilityPermissionChecking, InputSessionSecurityChecking {
        func inject(_: InjectedHIDAction) throws(InputEngineError) {}

        func isAccessibilityTrusted() -> Bool {
            true
        }

        func isScreenLocked() -> Bool {
            false
        }

        func isSecureEventInputEnabled() -> Bool {
            false
        }
    }
#endif
