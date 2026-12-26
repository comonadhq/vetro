import Foundation
import Synchronization

final class ManualTestClock: Clock {
    struct Instant: InstantProtocol {
        let offset: Duration

        func advanced(by duration: Duration) -> Self {
            Self(offset: offset + duration)
        }

        func duration(to other: Self) -> Duration {
            other.offset - offset
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.offset < rhs.offset
        }
    }

    private struct Sleeper {
        let id: UUID
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct SleepCountWaiter {
        let id: UUID
        let target: Int
        let continuation: CheckedContinuation<Void, any Error>
    }

    private enum Registration {
        case cancelled
        case due
        case waiting
    }

    private struct State {
        var now = Instant(offset: .zero)
        var sleepers: [Sleeper] = []
        var sleepCountWaiters: [SleepCountWaiter] = []
    }

    private let state = Mutex(State())

    var now: Instant {
        state.withLock { $0.now }
    }

    var minimumResolution: Duration {
        .zero
    }

    var pendingSleepCount: Int {
        state.withLock { $0.sleepers.count }
    }

    func sleep(until deadline: Instant, tolerance _: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let result = state.withLock { state -> (Registration, [SleepCountWaiter]) in
                    guard !Task.isCancelled else {
                        return (.cancelled, [])
                    }
                    guard deadline > state.now else {
                        return (.due, [])
                    }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    let count = state.sleepers.count
                    let ready = state.sleepCountWaiters.filter { count >= $0.target }
                    state.sleepCountWaiters.removeAll { count >= $0.target }
                    return (.waiting, ready)
                }
                result.1.forEach { $0.continuation.resume() }
                switch result.0 {
                case .cancelled:
                    continuation.resume(throwing: CancellationError())
                case .due:
                    continuation.resume()
                case .waiting:
                    break
                }
            }
        } onCancel: {
            let cancelled = state.withLock { state -> Sleeper? in
                guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else {
                    return nil
                }
                return state.sleepers.remove(at: index)
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
    }

    func waitUntilPendingSleepCount(atLeast target: Int) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let registration = state.withLock { state -> Registration in
                    guard !Task.isCancelled else {
                        return .cancelled
                    }
                    guard state.sleepers.count < target else {
                        return .due
                    }
                    state.sleepCountWaiters.append(
                        SleepCountWaiter(id: id, target: target, continuation: continuation)
                    )
                    return .waiting
                }
                switch registration {
                case .cancelled:
                    continuation.resume(throwing: CancellationError())
                case .due:
                    continuation.resume()
                case .waiting:
                    break
                }
            }
        } onCancel: {
            let cancelled = state.withLock { state -> SleepCountWaiter? in
                guard let index = state.sleepCountWaiters.firstIndex(where: { $0.id == id }) else {
                    return nil
                }
                return state.sleepCountWaiters.remove(at: index)
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
    }

    func advanceToNextDeadline() {
        let wait = state.withLock { state in state.sleepers.map(\.deadline).min().map { state.now.duration(to: $0) } }
        if let wait {
            advance(by: wait)
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { state -> [Sleeper] in
            state.now = state.now.advanced(by: duration)
            let now = state.now
            let due = state.sleepers.filter { $0.deadline <= now }
            state.sleepers.removeAll { $0.deadline <= now }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }
}

final class IdleTimeExecutor: TaskExecutor {
    private let clock: ManualTestClock
    private let queue = DispatchQueue(label: "vetro.test.idle-time")
    private let openJobs = Mutex(0)

    init(clock: ManualTestClock) {
        self.clock = clock
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        openJobs.withLock { $0 += 1 }
        queue.async { [self] in
            job.runSynchronously(on: asUnownedTaskExecutor())
            let isIdle = openJobs.withLock { count in
                count -= 1
                return count == 0
            }
            if isIdle {
                clock.advanceToNextDeadline()
            }
        }
    }
}
