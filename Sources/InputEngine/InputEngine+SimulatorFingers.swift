import CoreProtocol

public extension InputEngine {
    nonisolated var simulatorInFront: SimulatorInFront {
        simulator?.inFront() ?? .none
    }
}

extension InputEngine {
    func injectSimulatorFingers(
        _ fingers: SimulatorFingers?,
        geometry: InputSurfaceGeometry
    ) throws(InputEngineError) {
        guard let fingers else {
            let lift = tracker.liftFingers()
            pendingReleaseActions += lift.releases
            try inject(lift.drags)
            try deliverPendingReleasesOrThrow()
            return
        }
        guard let simulator, case let .ready(optionStaysDown) = simulator.inFront() else {
            if tracker.hasHeldInputs {
                releaseAllInputs(reason: .surfaceChanged)
            }
            throw .focusedApplicationNotFrontmost
        }
        if case let .window(window) = geometry, let checker = liveWindowChecker {
            try validateLiveWindow(checker.validateWindow(window, target: .frontmostApplication))
        }
        guard let first = geometry.point(of: fingers.first), let second = geometry.point(of: fingers.second) else {
            throw .pointerOutsideSurface
        }
        let pair = FingerPair(first: first, second: second)
        switch tracker.fingerGesture {
        case .refused:
            return
        case .mirrored:
            try inject(tracker.moveFingers(to: pair))
        case .none:
            try press(pair, in: simulator, optionStaysDown: optionStaysDown, geometry: geometry)
        }
    }

    private func press(
        _ pair: FingerPair,
        in simulator: any SimulatorFinding,
        optionStaysDown: Bool,
        geometry: InputSurfaceGeometry
    ) throws(InputEngineError) {
        guard let mirrored = Self.start(of: pair, in: simulator, optionStaysDown: optionStaysDown) else {
            tracker.fingerGesture = .refused
            return
        }
        if case let .window(window) = geometry, let checker = liveWindowChecker {
            try validateLiveWindow(checker.validateWindow(window, target: .pointer(mirrored.pointer)))
        }
        enqueueAndDeliverReleases(reason: .gatedAction, canDeliverNow: false)
        try deliverPendingReleasesOrThrow()
        try inject(tracker.pressFingers(mirrored))
    }

    private static func start(
        of pair: FingerPair,
        in simulator: any SimulatorFinding,
        optionStaysDown: Bool
    ) -> MirroredFingers? {
        let answer = simulator.screen(at: pair.first)
        guard answer != .beside, simulator.screen(at: pair.second) == answer else {
            return nil
        }
        guard case let .screen(screen) = answer else {
            return MirroredFingers(pair, screen: nil, optionStaysDown: optionStaysDown)
        }
        let mirrored = MirroredFingers(pair, screen: screen, optionStaysDown: optionStaysDown)
        return simulator.screen(at: mirrored.pointer) == answer ? mirrored : nil
    }
}

private extension InputSurfaceGeometry {
    func point(of finger: TouchPoint) -> GlobalPointerPoint? {
        switch self {
        case let .display(_, _, bounds):
            let point = bounds.point(normalizedX: finger.x, normalizedY: finger.y)
            return GlobalPointerPoint(x: point.x, y: point.y)
        case let .window(geometry):
            return geometry.point(normalizedX: finger.x, normalizedY: finger.y)
        }
    }
}
