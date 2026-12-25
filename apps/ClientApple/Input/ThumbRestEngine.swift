import CoreGraphics
import Foundation

struct ThumbRestEngine: Equatable, Sendable {
    static let sideShare: CGFloat = 0.42
    static let leastApart: CGFloat = 0.45
    static let edgePoints: CGFloat = 20
    static let pairSeconds: TimeInterval = 0.30
    static let restSeconds: TimeInterval = 0.30
    static let stillPoints: CGFloat = 10
    static let takeBackPoints: CGFloat = 18

    struct Thumb: Equatable, Sendable {
        let id: Int
        let routing: FingerRouting
        let landedAt: TimeInterval
        var start: CGPoint
        var location: CGPoint

        init(id: Int, at point: CGPoint, routing: FingerRouting, landedAt: TimeInterval) {
            self.id = id
            self.routing = routing
            self.landedAt = landedAt
            start = point
            location = point
        }

        var travel: CGFloat {
            TrackpadGestureEngine.distance(from: start, to: location)
        }
    }

    enum Phase: Equatable, Sendable {
        case idle
        case one(Thumb)
        case resting([Thumb], since: TimeInterval)
        case rested([Thumb])
        case over
    }

    enum Step: Equatable, Sendable {
        case start
        case rest
        case stop
        case takeBack
    }

    private(set) var phase = Phase.idle
    private var fingers: Set<Int> = []

    var places: [CGPoint] {
        switch phase {
        case let .resting(thumbs, _), let .rested(thumbs): thumbs.map(\.location)
        case .idle, .one, .over: []
        }
    }

    mutating func began(_ thumb: Thumb, width: CGFloat, canRest: Bool) -> Step? {
        fingers.insert(thumb.id)
        switch phase {
        case .idle:
            phase = canRest ? .one(thumb) : .over
            return nil
        case let .one(first):
            guard canRest, Self.arePair(first, thumb, width: width) else {
                phase = .over
                return nil
            }
            phase = .resting([first, thumb], since: thumb.landedAt)
            return .start
        case .resting:
            phase = .over
            return .stop
        case .rested, .over:
            phase = .over
            return nil
        }
    }

    mutating func moved(id: Int, to point: CGPoint) -> Step? {
        switch phase {
        case var .one(thumb) where thumb.id == id:
            thumb.location = point
            phase = thumb.travel > Self.stillPoints ? .over : .one(thumb)
            return nil
        case let .resting(thumbs, since):
            let moved = Self.move(id, to: point, in: thumbs)
            let isStill = moved.allSatisfy { $0.travel <= Self.stillPoints }
            phase = isStill ? .resting(moved, since: since) : .over
            return isStill ? nil : .stop
        case let .rested(thumbs):
            let moved = Self.move(id, to: point, in: thumbs)
            let isStill = moved.allSatisfy { $0.travel < Self.takeBackPoints }
            phase = isStill ? .rested(moved) : .over
            return isStill ? nil : .takeBack
        case .idle, .one, .over:
            return nil
        }
    }

    mutating func ended(id: Int) -> Step? {
        fingers.remove(id)
        let wasResting = if case .resting = phase { true } else { false }
        phase = fingers.isEmpty ? .idle : .over
        return wasResting ? .stop : nil
    }

    mutating func otherGestureStarts() -> Step? {
        let step: Step? = switch phase {
        case .resting: .stop
        case .rested: .takeBack
        case .idle, .one, .over: nil
        }
        if step != nil {
            phase = .over
        }
        return step
    }

    mutating func timePassed(to time: TimeInterval, canRest: Bool) -> Step? {
        guard case let .resting(thumbs, since) = phase, time - since >= Self.restSeconds else {
            return nil
        }
        guard canRest else {
            phase = .over
            return .stop
        }
        phase = .rested(thumbs.map { thumb in
            Thumb(id: thumb.id, at: thumb.location, routing: thumb.routing, landedAt: thumb.landedAt)
        })
        return .rest
    }

    private static func arePair(_ first: Thumb, _ second: Thumb, width: CGFloat) -> Bool {
        let (left, right) = first.location.x < second.location.x
            ? (first.location.x, second.location.x) : (second.location.x, first.location.x)
        return first.routing == second.routing
            && second.landedAt - first.landedAt <= pairSeconds
            && left >= edgePoints && left <= sideShare * width
            && right <= width - edgePoints && right >= (1 - sideShare) * width
            && right - left >= leastApart * width
    }

    private static func move(_ id: Int, to point: CGPoint, in thumbs: [Thumb]) -> [Thumb] {
        thumbs.map { thumb in
            var moved = thumb
            if thumb.id == id {
                moved.location = point
            }
            return moved
        }
    }
}
