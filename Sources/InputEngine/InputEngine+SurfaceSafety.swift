import CoreProtocol
import Foundation

public extension InputEngine {
    var currentSurfaceState: InputSurfaceState {
        surfaceState
    }

    var hasReadySurface: Bool {
        if case .ready = surfaceState {
            return true
        }
        return false
    }

    var activeSurfaceToken: SurfaceToken? {
        if case let .ready(geometry) = surfaceState {
            return geometry.surface
        }
        return nil
    }

    func installSurfaceValidation(_ checker: any LiveWindowGeometryChecking) {
        liveWindowChecker = checker
    }

    func setSurfaceRevisionCounterForTesting(_ startingAt: UInt64) {
        surfaceRevisionCounter = RevisionCounter(startingAt: startingAt)
    }

    func beginSurfaceChange(
        sessionID: UUID,
        reason _: SurfaceChangeReason
    ) throws(InputEngineError) -> SurfaceToken {
        guard activeSessionID == sessionID else {
            throw .sessionInactive
        }
        releaseAllInputs(reason: .surfaceChanged)
        let nextRevision: UInt64
        do {
            nextRevision = try surfaceRevisionCounter.next()
        } catch {
            surfaceState = .unavailable
            throw .surfaceRevisionExhausted
        }
        guard let token = try? SurfaceToken(sessionID: sessionID, revision: nextRevision) else {
            surfaceState = .unavailable
            throw .surfaceRevisionExhausted
        }
        surfaceState = .changing(token)
        return token
    }

    @discardableResult
    func commitSurface(_ geometry: InputSurfaceGeometry, token: SurfaceToken) -> Bool {
        guard activeSessionID == token.sessionID,
              surfaceState == .changing(token),
              geometry.surface == token
        else {
            return false
        }
        if case let .display(_, _, bounds) = geometry {
            displayBounds = bounds
        }
        surfaceState = .ready(geometry)
        return true
    }

    func invalidateSurface(
        sessionID: UUID,
        token: SurfaceToken? = nil,
        reason: SurfaceChangeReason
    ) {
        guard activeSessionID == sessionID else {
            return
        }
        if let token {
            let matches: Bool = switch surfaceState {
            case let .changing(pending):
                pending == token
            case let .ready(geometry):
                geometry.surface == token
            case .unavailable:
                false
            }
            guard matches else {
                return
            }
        }
        surfaceState = .unavailable
        let releaseReason: InputReleaseReason = reason == .disconnect ? .disconnect : .surfaceChanged
        releaseAllInputs(reason: releaseReason)
    }

    func handleSurfaceInput(
        _ input: SurfaceInput,
        sessionID: UUID,
        sessionPhase: SessionPhase
    ) throws(InputEngineError) {
        let secureInputActive = try validateManualInputGate(sessionID: sessionID, sessionPhase: sessionPhase)
        if secureInputActive, case .dictatedText = input.event {
            throw .secureEventInputActive
        }
        let geometry = try readySurface(revision: input.surfaceRevision, sessionID: sessionID)
        if case let .device(device) = input.event {
            try injectDevice(device, geometry: geometry)
            return
        }
        if case let .contentZoom(phase, magnificationDelta) = input.event {
            if case let .window(windowGeometry) = geometry, let checker = liveWindowChecker {
                try validateLiveWindow(checker.validateWindow(windowGeometry, target: .frontmostApplication))
            }
            try injectContentZoom(
                phase: phase,
                magnificationDelta: Double(magnificationDelta),
                secureInputActive: secureInputActive
            )
            return
        }
        try inject(
            translateForSurface(input.event, geometry: geometry),
            secureInputActive: secureInputActive
        )
    }

    private func injectDevice(
        _ input: DeviceInput,
        geometry: InputSurfaceGeometry
    ) throws(InputEngineError) {
        switch input {
        case let .simulatorFingers(fingers):
            try injectSimulatorFingers(fingers, geometry: geometry)
        case let .pencil(pencil):
            try injectPencil(pencil, geometry: geometry)
        case let .gameMouse(mouse):
            try injectGameMouse(mouse, geometry: geometry)
        case let .gamepad(state):
            try injectGamepad(state, geometry: geometry)
        }
    }

    func readySurface(revision: UInt64, sessionID: UUID) throws(InputEngineError) -> InputSurfaceGeometry {
        guard case let .ready(geometry) = surfaceState else {
            throw .surfaceUnavailable
        }
        guard geometry.surface.sessionID == sessionID, geometry.surface.revision == revision else {
            throw .staleSurfaceToken
        }
        return geometry
    }

    private func translateForSurface(
        _ event: InputEvent,
        geometry: InputSurfaceGeometry
    ) throws(InputEngineError) -> [InjectedHIDAction] {
        switch geometry {
        case let .display(_, _, bounds):
            tracker.translate(event, bounds: bounds, layout: injector.keyLayout)
        case let .window(windowGeometry):
            try translateForWindow(event, geometry: windowGeometry)
        }
    }

    private func translateForWindow(
        _ event: InputEvent,
        geometry: WindowInputGeometry
    ) throws(InputEngineError) -> [InjectedHIDAction] {
        let mappedPoint: GlobalPointerPoint?
        let validationTarget: WindowValidationTarget
        switch event {
        case let .pointerMove(x, y):
            guard let resolved = geometry.point(normalizedX: x, normalizedY: y) else {
                throw .pointerOutsideSurface
            }
            mappedPoint = resolved
            validationTarget = .pointer(resolved)
        case let .pointerButton(button, isDown, x, y):
            if let resolved = geometry.point(normalizedX: x, normalizedY: y) {
                mappedPoint = resolved
                validationTarget = .pointer(resolved)
            } else {
                if !isDown, tracker.heldMouseButtons.contains(button) {
                    releaseAllInputs(reason: .surfaceChanged)
                }
                throw .pointerOutsideSurface
            }
        case .scroll:
            if let checker = liveWindowChecker {
                guard let livePoint = checker.currentPointerLocation() else {
                    liftHeldInputs()
                    throw .surfaceOccluded
                }
                mappedPoint = livePoint
                validationTarget = .pointer(livePoint)
            } else {
                mappedPoint = nil
                validationTarget = .frontmostApplication
            }
        case .key, .dictatedText, .typedText, .systemAction, .contentZoom, .device:
            mappedPoint = nil
            validationTarget = .frontmostApplication
        }

        if let checker = liveWindowChecker {
            try validateLiveWindow(checker.validateWindow(geometry, target: validationTarget))
        }
        return tracker.translate(event, mappedPoint: mappedPoint, layout: injector.keyLayout)
    }

    func validateLiveWindow(_ status: WindowInputValidation) throws(InputEngineError) {
        switch status {
        case .valid:
            return
        case .geometryChanged, .unavailable:
            surfaceState = .unavailable
            releaseAllInputs(reason: .surfaceChanged)
            throw .surfaceGeometryChanged
        case .occluded:
            liftHeldInputs()
            throw .surfaceOccluded
        case .notFrontmost:
            liftHeldInputs()
            throw .focusedApplicationNotFrontmost
        }
    }
}
