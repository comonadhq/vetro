#if os(macOS)
    import Testing

    func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @Sendable () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("Timed out waiting for async capture condition")
    }
#endif
