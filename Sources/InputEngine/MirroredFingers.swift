import CoreProtocol

struct FingerPair: Equatable, Sendable {
    let first: GlobalPointerPoint
    let second: GlobalPointerPoint

    var middle: GlobalPointerPoint {
        GlobalPointerPoint(x: (first.x + second.x) / 2, y: (first.y + second.y) / 2)
    }

    var half: GlobalPointerPoint {
        first - middle
    }
}

enum FingerGesture: Equatable, Sendable {
    case none
    case refused
    case mirrored(MirroredFingers)
}

struct MirroredFingers: Equatable, Sendable {
    let optionStaysDown: Bool
    private(set) var pointer: GlobalPointerPoint
    private var wanted: FingerPair
    private var middle: GlobalPointerPoint
    private var half: GlobalPointerPoint

    init(_ pair: FingerPair, screen: SurfaceRect?, optionStaysDown: Bool) {
        self.optionStaysDown = optionStaysDown
        let center = screen.map { GlobalPointerPoint(x: $0.x + $0.width / 2, y: $0.y + $0.height / 2) } ?? pair.middle
        pointer = (center + pair.half).rounded
        wanted = pair
        middle = pair.middle
        half = pair.half
    }

    mutating func step(to pair: FingerPair) -> InjectedHIDAction? {
        wanted = pair
        let slide = pair.middle - middle
        let turn = pair.half - half
        return slide.squaredLength >= turn.squaredLength ? moveBoth(by: slide) : moveApart(by: turn)
    }

    mutating func finish() -> [InjectedHIDAction] {
        [moveBoth(by: wanted.middle - middle), moveApart(by: wanted.half - half)].compactMap(\.self)
    }

    private mutating func moveBoth(by distance: GlobalPointerPoint) -> InjectedHIDAction? {
        let moved = drag(by: distance)
        middle += moved
        return action(after: moved, modifiers: [.option, .shift])
    }

    private mutating func moveApart(by distance: GlobalPointerPoint) -> InjectedHIDAction? {
        let moved = drag(by: distance)
        half += moved
        return action(after: moved, modifiers: [.option])
    }

    private mutating func drag(by distance: GlobalPointerPoint) -> GlobalPointerPoint {
        let start = pointer
        pointer = (start + distance).rounded
        return pointer - start
    }

    private func action(after moved: GlobalPointerPoint, modifiers: KeyModifiers) -> InjectedHIDAction? {
        guard moved.squaredLength > 0 else {
            return nil
        }
        return .mouseDragged(button: .left, x: pointer.x, y: pointer.y, modifiers: modifiers)
    }
}

extension HeldInputTracker {
    mutating func pressFingers(_ fingers: MirroredFingers) -> [InjectedHIDAction] {
        hold(fingers)
        let point = fingers.pointer
        let press = InjectedHIDAction.mouseButton(
            button: .left,
            isDown: true,
            x: point.x,
            y: point.y,
            modifiers: [.option]
        )
        guard fingers.optionStaysDown else {
            return [press]
        }
        activeModifiers = [.option]
        return [.modifierFlags([.option]), .mouseMove(x: point.x, y: point.y, modifiers: [.option]), press]
    }

    mutating func moveFingers(to pair: FingerPair) -> [InjectedHIDAction] {
        guard case var .mirrored(fingers) = fingerGesture else {
            return []
        }
        let step = fingers.step(to: pair)
        hold(fingers)
        return [step].compactMap(\.self)
    }

    mutating func liftFingers() -> (drags: [InjectedHIDAction], releases: [InjectedHIDAction]) {
        defer { fingerGesture = .none }
        guard case var .mirrored(fingers) = fingerGesture else {
            return ([], [])
        }
        let drags = fingers.finish()
        hold(fingers)
        heldMouseButtons.remove(.left)
        let point = fingers.pointer
        var releases = [InjectedHIDAction.mouseButton(button: .left, isDown: false, x: point.x, y: point.y)]
        if fingers.optionStaysDown {
            activeModifiers.remove(.option)
            releases.append(.modifierFlags(activeModifiers))
        }
        return (drags, releases)
    }

    var modifiersOfTheFingers: KeyModifiers {
        if case let .mirrored(fingers) = fingerGesture, fingers.optionStaysDown { [.option] } else { [] }
    }

    private mutating func hold(_ fingers: MirroredFingers) {
        fingerGesture = .mirrored(fingers)
        heldMouseButtons = [.left]
        lastPointerX = fingers.pointer.x
        lastPointerY = fingers.pointer.y
    }
}

private extension GlobalPointerPoint {
    static func + (left: Self, right: Self) -> Self {
        Self(x: left.x + right.x, y: left.y + right.y)
    }

    static func - (left: Self, right: Self) -> Self {
        Self(x: left.x - right.x, y: left.y - right.y)
    }

    static func += (left: inout Self, right: Self) {
        left = left + right
    }

    var rounded: Self {
        Self(x: x.rounded(), y: y.rounded())
    }

    var squaredLength: Double {
        x * x + y * y
    }
}
