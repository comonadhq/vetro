import CoreGraphics
import CoreProtocol

struct TurnMeter: Equatable, Sendable {
    static let pointsPerFingerPoint = 2.0
    static let fastestTurn = 1400.0

    private var rest = CGSize.zero

    mutating func fingerMoved(_ step: CGSize, speed: Double) -> GameMouse? {
        let gain = Self.pointsPerFingerPoint * speed
        return add(CGSize(width: step.width * gain, height: step.height * gain))
    }

    mutating func stickHeld(_ rate: CGSize, for seconds: Double, speed: Double) -> GameMouse? {
        let length = min(1, hypot(rate.width, rate.height))
        let gain = length * Self.fastestTurn * seconds * speed
        return add(CGSize(width: rate.width * gain, height: rate.height * gain))
    }

    private mutating func add(_ step: CGSize) -> GameMouse? {
        let limit = CGFloat(Int16.max)
        let whole = CGSize(
            width: min(max(rest.width + step.width, -limit), limit).rounded(.towardZero),
            height: min(max(rest.height + step.height, -limit), limit).rounded(.towardZero)
        )
        rest = CGSize(width: rest.width + step.width - whole.width, height: rest.height + step.height - whole.height)
        guard whole != .zero else {
            return nil
        }
        return .turn(deltaX: Int16(whole.width), deltaY: Int16(whole.height))
    }
}

enum TiltSteering {
    static let fullLock = 35.0
    static let center = 3.0
    private static let flattest = 0.35

    static func share(gravityX: Double, gravityY: Double) -> Double {
        let angle = atan2(gravityX, max(-gravityY, flattest)) * 180 / .pi
        let turned = max(0, abs(angle) - center) / (fullLock - center)
        return min(1, turned) * (angle < 0 ? -1 : 1)
    }
}

extension GamepadState {
    static func joined(_ states: [Self], tilt: Double) -> Self {
        var joined = states.reduce(.neutral) { first, second in
            Self(
                leftStick: first.leftStick.isFarther(than: second.leftStick) ? first.leftStick : second.leftStick,
                rightStick: first.rightStick.isFarther(than: second.rightStick) ? first.rightStick : second.rightStick,
                leftTrigger: max(first.leftTrigger, second.leftTrigger),
                rightTrigger: max(first.rightTrigger, second.rightTrigger),
                buttons: first.buttons.union(second.buttons)
            )
        }
        joined.leftStick = GamepadStick(right: joined.leftStick.right + tilt, up: joined.leftStick.up)
        return joined
    }
}

private extension GamepadStick {
    func isFarther(than other: Self) -> Bool {
        hypot(right, up) > hypot(other.right, other.up)
    }
}

enum GamepadFeel: Equatable, Sendable {
    case button
    case trigger
    case triggerReset
    case edge

    private static let triggers: Set<GamepadPart> = [.leftTrigger, .rightTrigger]
    private static let edges: Set<GamepadPart> = [.up, .down, .left, .right, .leftStick]
    private static let silent: Set<GamepadPart> = [.moveUp, .moveDown, .moveLeft, .moveRight]

    static func between(_ old: Set<GamepadPart>, _ new: Set<GamepadPart>) -> Self? {
        let pressed = new.subtracting(old).subtracting(silent)
        if !pressed.isDisjoint(with: triggers) {
            return .trigger
        }
        if !pressed.isEmpty {
            return pressed.isSubset(of: edges) ? .edge : .button
        }
        return old.subtracting(new).isDisjoint(with: triggers) ? nil : .triggerReset
    }
}

extension GamepadControl {
    var tap: GamepadState {
        switch self {
        case .a: GamepadState(buttons: .a)
        case .b: GamepadState(buttons: .b)
        case .x: GamepadState(buttons: .x)
        case .y: GamepadState(buttons: .y)
        case .leftShoulder: GamepadState(buttons: .leftShoulder)
        case .rightShoulder: GamepadState(buttons: .rightShoulder)
        case .options: GamepadState(buttons: .options)
        case .menu: GamepadState(buttons: .menu)
        case .leftTrigger: GamepadState(leftTrigger: .max)
        case .rightTrigger: GamepadState(rightTrigger: .max)
        case .leftStick, .rightStick, .directions: .neutral
        }
    }
}
