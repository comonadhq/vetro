public struct SlidingWindow: Equatable, Sendable {
    public let limit: Int
    public let length: Duration
    private var times: [ContinuousClock.Instant] = []

    public init(limit: Int, length: Duration) {
        self.limit = limit
        self.length = length
    }

    public func placesLeft(at now: ContinuousClock.Instant) -> Int {
        max(0, limit - times.count { now - $0 < length })
    }

    public mutating func use(at now: ContinuousClock.Instant) {
        times.removeAll { now - $0 >= length }
        times.append(now)
    }
}
