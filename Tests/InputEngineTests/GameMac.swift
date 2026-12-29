#if os(macOS)
    import CoreProtocol
    import Foundation
    import Synchronization
    import Testing
    @testable import InputEngine

    final class GamepadDevice: VirtualGamepadPort {
        private let log = Mutex<[Data]>([])
        private let closed = Mutex(false)

        var isClosed: Bool { closed.withLock { $0 } }

        func close() { closed.withLock { $0 = true } }

        var reports: [Data] {
            log.withLock { $0 }
        }

        func send(_ report: Data) throws(InputEngineError) {
            closed.withLock { $0 = false }
            log.withLock { $0.append(report) }
        }
    }

    final class GameMac: HIDEventInjector, AccessibilityPermissionChecking, InputSessionSecurityChecking,
        LiveWindowGeometryChecking {
        static let session = UUID()
        static let phase = SessionPhase.active(peerID: "phone", inputEnabled: true, activeDisplayID: 1)

        private let log = Mutex<[InjectedHIDAction]>([])
        private let place = Mutex<GlobalPointerPoint?>(GlobalPointerPoint(x: 300, y: 200))
        private let failsNext = Mutex(false)
        let trusted = Mutex(true)

        var actions: [InjectedHIDAction] {
            log.withLock { $0 }
        }

        func movePointer(to point: GlobalPointerPoint?) {
            place.withLock { $0 = point }
        }

        func failNext() {
            failsNext.withLock { $0 = true }
        }

        func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
            let fails = failsNext.withLock { fails in
                defer { fails = false }
                return fails
            }
            guard !fails else {
                throw .eventCreationFailed("planned")
            }
            log.withLock { $0.append(action) }
        }

        func currentPointerLocation() -> GlobalPointerPoint? {
            place.withLock { $0 }
        }

        func validateWindow(_: WindowInputGeometry, target: WindowValidationTarget) -> WindowInputValidation {
            target == .pointer(GlobalPointerPoint(x: 301, y: 200)) ? .occluded : .valid
        }

        func isAccessibilityTrusted() -> Bool {
            trusted.withLock { $0 }
        }

        func isScreenLocked() -> Bool {
            false
        }

        func isSecureEventInputEnabled() -> Bool {
            false
        }

        static func send(
            _ input: DeviceInput,
            to engine: InputEngine,
            phase: SessionPhase = phase
        ) async throws {
            let input = try SurfaceInput(surfaceRevision: 1, event: .device(input))
            try await engine.handleSurfaceInput(input, sessionID: session, sessionPhase: phase)
        }

        static func engine(
            injector: any HIDEventInjector,
            mac: GameMac,
            isWindow: Bool = false
        ) async throws -> InputEngine {
            let engine = InputEngine(
                injector: injector,
                permissionChecker: mac,
                sessionSecurityChecker: mac,
                liveWindowChecker: mac
            )
            await engine.activateSession(session, inputEnabled: true)
            let token = try await engine.beginSurfaceChange(sessionID: session, reason: .selection)
            let window = try WindowInputGeometry(
                identity: WindowIdentity(windowID: 1, ownerPID: 1, catalogRevision: 1),
                surface: token,
                windowFrameGlobalPoints: SurfaceRect(x: 200, y: 100, width: 400, height: 300),
                contentInWindowPoints: SurfaceRect(x: 0, y: 100, width: 400, height: 200),
                contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 800, height: 400),
                videoSize: ViewportPixels(width: 800, height: 400)
            )
            let bounds = DisplayBounds(originX: 100, originY: 0, width: 1000, height: 800)
            let geometry = isWindow
                ? InputSurfaceGeometry.window(window) : .display(surface: token, id: 1, bounds: bounds)
            #expect(await engine.commitSurface(geometry, token: token))
            return engine
        }
    }
#endif
