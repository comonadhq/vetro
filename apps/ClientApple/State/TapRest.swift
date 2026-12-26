import Foundation

struct TapRest: Equatable {
    static let time = Duration.milliseconds(700)

    private var end: ContinuousClock.Instant?

    mutating func start(at now: ContinuousClock.Instant = .now) {
        end = now + Self.time
    }

    func isOver(at now: ContinuousClock.Instant = .now) -> Bool {
        end.map { $0 <= now } ?? true
    }
}
