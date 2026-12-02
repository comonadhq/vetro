import Foundation
import Synchronization

public protocol SocketLifetime: Sendable {
    func abort()
    func waitForClosure() async
}

public final class CompositeSocketLifetime: SocketLifetime, Sendable {
    private struct State {
        var isAborted = false
        var aborts: [@Sendable () -> Void] = []
        var closures: [@Sendable () async -> Void] = []
    }

    private let state = Mutex(State())

    public init() {}

    public var isAborted: Bool {
        state.withLock { $0.isAborted }
    }

    public func register(
        abort: @escaping @Sendable () -> Void,
        waitForClosure: @escaping @Sendable () async -> Void = {}
    ) {
        let shouldAbortImmediately: Bool = state.withLock { current in
            current.closures.append(waitForClosure)
            if current.isAborted {
                return true
            }
            current.aborts.append(abort)
            return false
        }
        if shouldAbortImmediately {
            abort()
        }
    }

    public func abort() {
        let handlers: [@Sendable () -> Void] = state.withLock { current in
            current.isAborted = true
            let pending = current.aborts
            current.aborts.removeAll()
            return pending
        }
        for handler in handlers {
            handler()
        }
    }

    public func waitForClosure() async {
        abort()
        let closures: [@Sendable () async -> Void] = state.withLock { current in
            let pending = current.closures
            current.closures.removeAll()
            return pending
        }
        for closure in closures {
            await closure()
        }
    }
}

private enum SocketDeadlineRaceResult<Value: Sendable>: Sendable {
    case completed(Result<Value, NetworkAdapterError>)
    case timedOut
}

private final class DeadlineTimeoutFlag: Sendable {
    private let flag = Mutex(false)

    func markTimedOut() {
        flag.withLock { $0 = true }
    }

    var isTimedOut: Bool {
        flag.withLock { $0 }
    }
}

public func withSocketDeadline<Value: Sendable>(
    _ deadline: ContinuousClock.Instant,
    lifetime: any SocketLifetime,
    operation: @escaping @Sendable () async throws -> Value
) async throws(NetworkAdapterError) -> Value {
    if Task.isCancelled {
        await abortAndClose(lifetime)
        throw .connectionClosed
    }
    let remaining = deadline - ContinuousClock.now
    guard remaining > .zero else {
        await abortAndClose(lifetime)
        throw .requestTimedOut
    }

    let result = await runSocketDeadlineRace(
        remaining: remaining,
        lifetime: lifetime,
        operation: operation
    )
    switch result {
    case let .success(value):
        if Task.isCancelled {
            await abortAndClose(lifetime)
            throw .connectionClosed
        }
        return value
    case let .failure(error):
        await abortAndClose(lifetime)
        throw error
    }
}

private func abortAndClose(_ lifetime: any SocketLifetime) async {
    lifetime.abort()
    await lifetime.waitForClosure()
}

private func runSocketDeadlineRace<Value: Sendable>(
    remaining: Duration,
    lifetime: any SocketLifetime,
    operation: @escaping @Sendable () async throws -> Value
) async -> Result<Value, NetworkAdapterError> {
    let didTimeOut = DeadlineTimeoutFlag()
    return await withTaskCancellationHandler {
        await withTaskGroup(of: SocketDeadlineRaceResult<Value>.self) { group in
            group.addTask {
                await executeDeadlineOperation(operation)
            }
            group.addTask {
                do {
                    try await Task.sleep(for: remaining)
                    didTimeOut.markTimedOut()
                    lifetime.abort()
                } catch {}
                return .timedOut
            }
            let first = await group.next()
            group.cancelAll()
            while await group.next() != nil {}
            return resolveDeadlineOutcome(first, didTimeOut: didTimeOut.isTimedOut)
        }
    } onCancel: {
        lifetime.abort()
    }
}

private func executeDeadlineOperation<Value: Sendable>(
    _ operation: @Sendable () async throws -> Value
) async -> SocketDeadlineRaceResult<Value> {
    do {
        return try await .completed(.success(operation()))
    } catch let error as NetworkAdapterError {
        return .completed(.failure(error))
    } catch is CancellationError {
        return .completed(.failure(.connectionClosed))
    } catch let error as URLError where error.code == .timedOut {
        return .completed(.failure(.requestTimedOut))
    } catch {
        return .completed(.failure(.connectionFailed(error.localizedDescription)))
    }
}

private func resolveDeadlineOutcome<Value: Sendable>(
    _ first: SocketDeadlineRaceResult<Value>?,
    didTimeOut: Bool
) -> Result<Value, NetworkAdapterError> {
    switch first {
    case let .completed(outcome):
        if didTimeOut {
            .failure(.requestTimedOut)
        } else {
            outcome
        }
    case .timedOut, nil:
        if Task.isCancelled {
            .failure(.connectionClosed)
        } else {
            .failure(.requestTimedOut)
        }
    }
}

public func deadlineFromNow(seconds: TimeInterval) -> ContinuousClock.Instant {
    let clamped = max(0.001, seconds)
    return ContinuousClock.now + .seconds(clamped)
}
