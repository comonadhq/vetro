struct WaitClock: Sendable {
    let now: @Sendable () -> ContinuousClock.Instant
    let sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void

    static let live = Self(
        now: { ContinuousClock.now },
        sleepUntil: { deadline in
            try await Task.sleep(until: deadline)
        }
    )
}
