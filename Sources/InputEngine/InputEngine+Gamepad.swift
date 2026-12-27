import CoreProtocol

public struct MouseTurn: Equatable, Sendable {
    public let deltaX: Int
    public let deltaY: Int
    public let place: GlobalPointerPoint
    public let button: MouseButton?
    public let modifiers: KeyModifiers

    public init(deltaX: Int, deltaY: Int, place: GlobalPointerPoint, button: MouseButton?, modifiers: KeyModifiers) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.place = place
        self.button = button
        self.modifiers = modifiers
    }
}

public enum GameAction: Equatable, Sendable {
    case turn(MouseTurn)
    case gamepad(GamepadState)
}

extension InputEngine {
    func injectGameMouse(_ mouse: GameMouse, geometry: InputSurfaceGeometry) throws(InputEngineError) {
        if case let .button(button, isDown: false) = mouse {
            try deliverRelease(tracker.liftGameButton(button))
        } else {
            try inject(tracker.translateGameMouse(mouse, at: gamePlace(in: geometry)))
        }
    }

    func injectGamepad(_ state: GamepadState, geometry: InputSurfaceGeometry) throws(InputEngineError) {
        guard state != .neutral else {
            try deliverRelease(tracker.setGamepad(.neutral))
            return
        }
        if case let .window(window) = geometry, let checker = liveWindowChecker {
            try validateLiveWindow(checker.validateWindow(window, target: .frontmostApplication))
        }
        try inject(tracker.setGamepad(state))
    }

    private func deliverRelease(_ actions: [InjectedHIDAction]) throws(InputEngineError) {
        pendingReleaseActions += actions.map { clickCounter.counted($0, timing: clickTiming) }
        try deliverPendingReleasesOrThrow()
    }

    private func gamePlace(in geometry: InputSurfaceGeometry) throws(InputEngineError) -> GlobalPointerPoint {
        let pointer = liveWindowChecker?.currentPointerLocation()
        guard let place = pointer.flatMap({ geometry.contains($0) ? $0 : nil })
            ?? geometry.point(of: TouchPoint(x: 0.5, y: 0.5))
        else {
            throw .pointerOutsideSurface
        }
        if case let .window(window) = geometry, let checker = liveWindowChecker {
            try validateLiveWindow(checker.validateWindow(window, target: .pointer(place)))
        }
        return place
    }
}

extension HeldInputTracker {
    mutating func translateGameMouse(_ mouse: GameMouse, at place: GlobalPointerPoint) -> [InjectedHIDAction] {
        guard !isPointerTaken else {
            return []
        }
        switch mouse {
        case let .turn(deltaX, deltaY):
            return [.game(.turn(MouseTurn(
                deltaX: Int(deltaX),
                deltaY: Int(deltaY),
                place: place,
                button: primaryHeldMouseButton,
                modifiers: activeModifiers
            )))]
        case let .button(button, isDown):
            return translatePointerButton(button: button, isDown: isDown, x: place.x, y: place.y)
        }
    }

    mutating func liftGameButton(_ button: MouseButton) -> [InjectedHIDAction] {
        guard heldMouseButtons.contains(button) else {
            return []
        }
        return translatePointerButton(button: button, isDown: false, x: lastPointerX, y: lastPointerY)
    }

    mutating func setGamepad(_ state: GamepadState) -> [InjectedHIDAction] {
        gamepad = state
        return [.game(.gamepad(state))]
    }

    mutating func releaseGamepad() -> [InjectedHIDAction] {
        gamepad == .neutral ? [] : setGamepad(.neutral)
    }
}

private extension InputSurfaceGeometry {
    func contains(_ point: GlobalPointerPoint) -> Bool {
        switch self {
        case let .display(_, _, bounds):
            (bounds.originX ..< bounds.originX + bounds.width).contains(point.x)
                && (bounds.originY ..< bounds.originY + bounds.height).contains(point.y)
        case let .window(window):
            window.contains(point)
        }
    }
}

private extension WindowInputGeometry {
    func contains(_ point: GlobalPointerPoint) -> Bool {
        let x = point.x - windowFrameGlobalPoints.x - contentInWindowPoints.x
        let y = point.y - windowFrameGlobalPoints.y - contentInWindowPoints.y
        return (0 ..< contentInWindowPoints.width).contains(x) && (0 ..< contentInWindowPoints.height).contains(y)
    }
}
