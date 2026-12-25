import CoreProtocol
import Foundation

public struct PenPoint: Equatable, Sendable {
    public static let lowestPressure = 1.0 / 255
    private static let lowestAltitude = Double.pi / 180

    public let x: Double
    public let y: Double
    public let pressure: Double
    public let tiltX: Double
    public let tiltY: Double

    public init(x: Double, y: Double, pressure: Double, tiltX: Double, tiltY: Double) {
        self.x = x
        self.y = y
        self.pressure = pressure
        self.tiltX = tiltX
        self.tiltY = tiltY
    }

    init(_ sample: PencilSample, at place: GlobalPointerPoint, isTipDown: Bool) {
        let steps = Double(UInt16.max)
        let altitude = max(Double(sample.altitude) / steps * .pi / 2, Self.lowestAltitude)
        let azimuth = Double(sample.azimuth) / steps * 2 * .pi
        self.init(
            x: place.x,
            y: place.y,
            pressure: isTipDown ? max(Double(sample.pressure) / steps, Self.lowestPressure) : 0,
            tiltX: Self.tilt(cos(azimuth), altitude: altitude),
            tiltY: Self.tilt(-sin(azimuth), altitude: altitude)
        )
    }

    private static func tilt(_ direction: Double, altitude: Double) -> Double {
        atan2(direction * cos(altitude), sin(altitude)) / (.pi / 2)
    }

    func lifted() -> Self {
        Self(x: x, y: y, pressure: 0, tiltX: tiltX, tiltY: tiltY)
    }
}

public enum PenAction: Equatable, Sendable {
    case enter(PenPoint)
    case hover(PenPoint)
    case down(PenPoint, clickCount: Int = 1)
    case drag(PenPoint)
    case up(PenPoint, clickCount: Int = 1)
    case leave(PenPoint)
}

enum HeldPen: Equatable, Sendable {
    case away
    case near(PenPoint)
    case down(PenPoint)

    var isDown: Bool {
        if case .down = self { true } else { false }
    }
}

extension HeldInputTracker {
    mutating func translatePencil(_ input: PencilInput, at places: [GlobalPointerPoint]) -> [InjectedHIDAction] {
        let lifts = if case .down = input { liftMouseButtons() } else { [InjectedHIDAction]() }
        let actions = penActions(for: input, at: places)
        if let last = lastPenPoint {
            lastPointerX = last.x
            lastPointerY = last.y
        }
        return lifts + actions.map { .pen($0, modifiers: activeModifiers) }
    }

    mutating func releasePen() -> [InjectedHIDAction] {
        defer { heldPen = .away }
        let actions: [PenAction] = switch heldPen {
        case .away: []
        case let .near(point): [.leave(point)]
        case let .down(point): [.up(point.lifted()), .leave(point.lifted())]
        }
        return actions.map { .pen($0, modifiers: []) }
    }

    private var lastPenPoint: PenPoint? {
        switch heldPen {
        case .away: nil
        case let .near(point), let .down(point): point
        }
    }

    private mutating func penActions(for input: PencilInput, at places: [GlobalPointerPoint]) -> [PenAction] {
        let touchingCount = switch input {
        case .down, .move: places.count
        case .up: places.count - 1
        case .hover, .cancel, .leave: 0
        }
        let points = zip(input.samples, places).enumerated().map { index, sample in
            PenPoint(sample.0, at: sample.1, isTipDown: index < touchingCount)
        }
        switch input {
        case .hover:
            return hover(over: points)
        case .down:
            return press(points)
        case .move:
            return drag(points)
        case .up:
            return lift(points)
        case .cancel:
            return lift([])
        case .leave:
            return leave()
        }
    }

    private mutating func enter(at point: PenPoint) -> [PenAction] {
        guard heldPen == .away else {
            return []
        }
        heldPen = .near(point.lifted())
        return [.enter(point.lifted())]
    }

    private mutating func hover(over points: [PenPoint]) -> [PenAction] {
        guard let point = points.last, !heldPen.isDown else {
            return []
        }
        let enter = enter(at: point)
        heldPen = .near(point)
        return enter + [.hover(point)]
    }

    private mutating func press(_ points: [PenPoint]) -> [PenAction] {
        guard let first = points.first else {
            return []
        }
        let earlier = lift([]) + enter(at: first)
        heldPen = .down(first)
        return earlier + [.down(first)] + drag(Array(points.dropFirst()))
    }

    private mutating func drag(_ points: [PenPoint]) -> [PenAction] {
        guard heldPen.isDown, let last = points.last else {
            return []
        }
        heldPen = .down(last)
        return points.map(PenAction.drag)
    }

    private mutating func lift(_ points: [PenPoint]) -> [PenAction] {
        guard case let .down(held) = heldPen else {
            return []
        }
        let last = points.last ?? held.lifted()
        heldPen = .near(last)
        return points.dropLast().map { .drag($0) } + [.up(last)]
    }

    private mutating func leave() -> [PenAction] {
        let lifted = lift([])
        guard case let .near(point) = heldPen else {
            return lifted
        }
        heldPen = .away
        return lifted + [.leave(point)]
    }
}
