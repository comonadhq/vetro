import CoreGraphics
import CoreProtocol
import Foundation

struct SimulatorFingerEngine: Equatable, Sendable {
    static let landingSeconds: TimeInterval = 0.08
    static let stillPoints: CGFloat = 4

    struct Finger: Equatable, Sendable {
        let id: Int
        var place: CGPoint
        var point: TouchPoint
    }

    enum Mode: Equatable, Sendable {
        case idle
        case landing(Finger)
        case one(Finger)
        case two(Finger, Finger)
        case finished
    }

    private(set) var mode = Mode.idle
    private var fingersDown: Set<Int> = []

    var isLanding: Bool {
        if case .landing = mode { true } else { false }
    }

    var holdsTheButton: Bool {
        switch mode {
        case .landing, .one, .two: true
        case .idle, .finished: false
        }
    }

    mutating func began(_ fingers: [Finger]) -> [InputEvent] {
        fingers.flatMap { finger -> [InputEvent] in
            fingersDown.insert(finger.id)
            switch mode {
            case .idle:
                mode = .landing(finger)
                return []
            case let .landing(first):
                mode = .two(first, finger)
                return [Self.pair(first, finger)]
            case let .one(first):
                mode = .two(first, finger)
                return [Self.button(at: first.point, isDown: false), Self.pair(first, finger)]
            case .two, .finished:
                return []
            }
        }
    }

    mutating func landed() -> [InputEvent] {
        guard case let .landing(finger) = mode else {
            return []
        }
        mode = .one(finger)
        return Self.press(at: finger.point)
    }

    mutating func moved(_ fingers: [Finger]) -> [InputEvent] {
        switch mode {
        case let .landing(start):
            guard let next = fingers.first(where: { $0.id == start.id }),
                  hypot(next.place.x - start.place.x, next.place.y - start.place.y) > Self.stillPoints
            else {
                return []
            }
            mode = .one(next)
            return Self.press(at: start.point) + [Self.move(to: next.point)]
        case let .one(finger):
            guard let next = fingers.first(where: { $0.id == finger.id }) else {
                return []
            }
            mode = .one(next)
            return [Self.move(to: next.point)]
        case let .two(first, second):
            let nextFirst = fingers.first { $0.id == first.id } ?? first
            let nextSecond = fingers.first { $0.id == second.id } ?? second
            guard nextFirst != first || nextSecond != second else {
                return []
            }
            mode = .two(nextFirst, nextSecond)
            return [Self.pair(nextFirst, nextSecond)]
        case .idle, .finished:
            return []
        }
    }

    mutating func ended(_ fingers: [Finger]) -> [InputEvent] {
        let moves = moved(fingers)
        fingersDown.subtract(fingers.map(\.id))
        let lifts = lift(fingers.map(\.id))
        if fingersDown.isEmpty {
            mode = .idle
        }
        return moves + lifts
    }

    mutating func ignored(_ fingers: [Finger]) -> [InputEvent] {
        let down = fingersDown.union(fingers.map(\.id))
        let lifts = cancel()
        (fingersDown, mode) = (down, .finished)
        return lifts
    }

    mutating func cancel() -> [InputEvent] {
        defer { self = Self() }
        return switch mode {
        case let .one(finger): [Self.button(at: finger.point, isDown: false)]
        case .two: [.device(.simulatorFingers(nil))]
        case .idle, .landing, .finished: []
        }
    }

    private mutating func lift(_ ids: [Int]) -> [InputEvent] {
        switch mode {
        case let .landing(finger) where ids.contains(finger.id):
            mode = .finished
            return Self.press(at: finger.point) + [Self.button(at: finger.point, isDown: false)]
        case let .one(finger) where ids.contains(finger.id):
            mode = .finished
            return [Self.button(at: finger.point, isDown: false)]
        case let .two(first, second) where ids.contains(first.id) || ids.contains(second.id):
            mode = .finished
            return [.device(.simulatorFingers(nil))]
        case .idle, .landing, .one, .two, .finished:
            return []
        }
    }

    private static func press(at point: TouchPoint) -> [InputEvent] {
        [move(to: point), button(at: point, isDown: true)]
    }

    private static func move(to point: TouchPoint) -> InputEvent {
        .pointerMove(normalizedX: point.x, normalizedY: point.y)
    }

    private static func button(at point: TouchPoint, isDown: Bool) -> InputEvent {
        .pointerButton(button: .left, isDown: isDown, normalizedX: point.x, normalizedY: point.y)
    }

    private static func pair(_ first: Finger, _ second: Finger) -> InputEvent {
        .device(.simulatorFingers(SimulatorFingers(first: first.point, second: second.point)))
    }
}
