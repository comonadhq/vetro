public struct JobSigns: Sendable {
    public static let longestAge = Duration.seconds(4)

    private var times: [UInt64: ContinuousClock.Instant] = [:]
    private var last: UInt64 = 0

    public init() {}

    public mutating func next(at now: ContinuousClock.Instant) -> UInt64 {
        times = times.filter { now - $0.value <= Self.longestAge }
        last += 1
        times[last] = now
        return last
    }

    public func end(of number: UInt64, at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        times[number].map { $0 + Self.longestAge }.flatMap { now <= $0 ? $0 : nil }
    }
}
