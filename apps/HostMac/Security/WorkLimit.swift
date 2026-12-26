import Foundation

struct WorkLimit: Sendable {
    let clock: any Clock<Duration>
    let now: @Sendable () -> ContinuousClock.Instant

    @MainActor
    func value<Value: Sendable>(
        until end: ContinuousClock.Instant,
        of work: @escaping @MainActor () async -> Value
    ) async -> Value? {
        let (stream, results) = AsyncStream.makeStream(of: Value?.self, bufferingPolicy: .bufferingOldest(1))
        let working = Task {
            let value = await work()
            results.yield(value)
        }
        let (clock, now) = (clock, now)
        let timer = Task {
            let left = max(.zero, end - now())
            guard await (try? sleepPowerClock(on: clock, duration: left)) != nil else {
                return
            }
            results.yield(nil)
        }
        defer {
            working.cancel()
            timer.cancel()
        }
        var iterator = stream.makeAsyncIterator()
        return await iterator.next().flatMap(\.self)
    }
}
