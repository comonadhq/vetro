import CoreGraphics
import CoreProtocol

struct GamepadTouchEngine: Equatable, Sendable {
    static let travel: CGFloat = 48
    static let runReach: CGFloat = 1.5
    static let keepsRunning: CGFloat = 1.3
    static let longestReach: CGFloat = 1.8
    static let turnReach: CGFloat = 1.3
    static let turnSlop: CGFloat = 10
    private static let directionShare: CGFloat = 0.38
    private static let directionCenter: CGFloat = 10

    struct Finger: Equatable, Sendable {
        let id: Int
        let place: CGPoint
    }

    struct Thumb: Equatable, Sendable {
        var origin: CGPoint
        var place: CGPoint

        var reach: CGSize {
            CGSize(
                width: (place.x - origin.x) / GamepadTouchEngine.travel,
                height: (place.y - origin.y) / GamepadTouchEngine.travel
            )
        }

        var length: CGFloat {
            hypot(reach.width, reach.height)
        }

        var share: CGSize {
            CGSize(width: reach.width / max(1, length), height: reach.height / max(1, length))
        }

        var stick: GamepadStick {
            GamepadStick(right: Double(share.width), up: Double(-share.height))
        }

        mutating func keepOriginNear() {
            guard length > GamepadTouchEngine.longestReach else {
                return
            }
            let left = 1 - GamepadTouchEngine.longestReach / length
            origin.x += (place.x - origin.x) * left
            origin.y += (place.y - origin.y) * left
        }
    }

    private enum Grip: Equatable, Sendable {
        case leftStick(isRunning: Bool)
        case rightStick
        case directions(center: CGPoint)
        case button(GamepadControl, turns: Bool, isTurning: Bool)
    }

    private struct Hold: Equatable, Sendable {
        var grip: Grip
        var thumb: Thumb
    }

    private var holds: [Int: Hold] = [:]
    private var turned = CGSize.zero

    var isIdle: Bool {
        holds.isEmpty
    }

    var leftThumb: Thumb? {
        holds.values.first { if case .leftStick = $0.grip { true } else { false } }?.thumb
    }

    var rightThumb: Thumb? {
        holds.values.first { $0.grip == .rightStick }?.thumb
    }

    var state: GamepadState {
        var state = GamepadState.neutral
        for hold in holds.values {
            switch hold.grip {
            case let .leftStick(isRunning):
                state.leftStick = hold.thumb.stick
                state.buttons.formUnion(isRunning ? .leftStick : [])
            case .rightStick:
                state.rightStick = hold.thumb.stick
            case let .directions(center):
                state.buttons.formUnion(Self.directions(from: center, to: hold.thumb.place))
            case let .button(control, _, _):
                state = GamepadState.joined([state, control.tap], tilt: 0)
            }
        }
        return state
    }

    var directState: GamepadState {
        var result = state
        guard rightThumb == nil else { return result }
        for hold in holds.values {
            if case .button(_, _, isTurning: true) = hold.grip {
                result = .joined([result, GamepadState(rightStick: hold.thumb.stick)], tilt: 0)
            }
        }
        return result
    }

    var turnRate: CGSize {
        guard let thumb = rightThumb, thumb.length > Self.turnReach else {
            return .zero
        }
        let share = min(1, (thumb.length - Self.turnReach) / (Self.longestReach - Self.turnReach))
        return CGSize(width: thumb.share.width * share, height: thumb.share.height * share)
    }

    mutating func takeTurn() -> CGSize {
        defer { turned = .zero }
        return turned
    }

    mutating func began(_ fingers: [Finger], in layout: GamepadLayout) {
        for finger in fingers {
            guard let grip = grip(for: finger.place, in: layout) else {
                continue
            }
            holds[finger.id] = Hold(grip: grip, thumb: Thumb(origin: finger.place, place: finger.place))
        }
    }

    mutating func moved(_ fingers: [Finger]) {
        for finger in fingers {
            guard var hold = holds[finger.id] else {
                continue
            }
            let step = CGSize(
                width: finger.place.x - hold.thumb.place.x,
                height: finger.place.y - hold.thumb.place.y
            )
            hold.thumb.place = finger.place
            switch hold.grip {
            case let .leftStick(isRunning):
                hold.thumb.keepOriginNear()
                let reach = isRunning ? Self.keepsRunning : Self.runReach
                hold.grip = .leftStick(isRunning: hold.thumb.length >= reach)
            case .rightStick:
                hold.thumb.keepOriginNear()
                turn(by: step)
            case .directions:
                break
            case let .button(control, turns, isTurning):
                let isFar = hold.thumb.length * Self.travel > Self.turnSlop
                if isTurning {
                    turn(by: step)
                }
                hold.grip = .button(control, turns: turns, isTurning: isTurning || (turns && isFar))
            }
            holds[finger.id] = hold
        }
    }

    mutating func ended(_ ids: [Int]) {
        for id in ids {
            holds[id] = nil
        }
    }

    mutating func cancel() {
        self = Self()
    }

    private mutating func turn(by step: CGSize) {
        turned.width += step.width
        turned.height += step.height
    }

    private func grip(for place: CGPoint, in layout: GamepadLayout) -> Grip? {
        switch layout.control(at: place) {
        case .leftStick: leftThumb == nil ? .leftStick(isRunning: false) : nil
        case .rightStick: rightThumb == nil ? .rightStick : nil
        case .directions: .directions(center: layout.frame(of: .directions).center)
        case let control?: .button(control, turns: layout.rightZone.contains(place), isTurning: false)
        case nil:
            if layout.leftZone.contains(place), leftThumb == nil {
                .leftStick(isRunning: false)
            } else if layout.rightZone.contains(place), rightThumb == nil {
                .rightStick
            } else {
                nil
            }
        }
    }

    private static func directions(from center: CGPoint, to place: CGPoint) -> GamepadButtons {
        let across = place.x - center.x
        let down = place.y - center.y
        let length = hypot(across, down)
        guard length > directionCenter else {
            return []
        }
        var buttons: GamepadButtons = []
        if abs(across) > directionShare * length {
            buttons.insert(across > 0 ? .right : .left)
        }
        if abs(down) > directionShare * length {
            buttons.insert(down > 0 ? .down : .up)
        }
        return buttons
    }
}

private extension CGRect {
    var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}
