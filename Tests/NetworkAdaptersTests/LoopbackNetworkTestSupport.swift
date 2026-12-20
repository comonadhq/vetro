import Foundation
import Synchronization
import Testing

final class LoopbackNetworkConcurrencyGate: Sendable {
    static let shared = LoopbackNetworkConcurrencyGate(limit: 1)

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var active = 0
        var waiters: [Waiter] = []
        var waiterObservers: [(minCount: Int, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private let limit: Int
    private let state = Mutex(State())

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    var activeCount: Int {
        state.withLock { $0.active }
    }

    var queuedWaiterCount: Int {
        state.withLock { $0.waiters.count }
    }

    func waitUntilWaiterCount(atLeast count: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let ready = state.withLock { current -> Bool in
                if current.waiters.count >= count {
                    return true
                }
                current.waiterObservers.append((minCount: count, continuation: continuation))
                return false
            }
            if ready {
                continuation.resume()
            }
        }
    }

    func withPermit<R: Sendable>(_ operation: @Sendable () async throws -> R) async throws -> R {
        try await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if tryAcquireImmediately() {
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await suspendUntilPermitted(waiterID: waiterID)
        } onCancel: {
            cancelWaiter(id: waiterID)
        }
    }

    private func tryAcquireImmediately() -> Bool {
        state.withLock { current in
            guard current.active < limit else {
                return false
            }
            current.active += 1
            return true
        }
    }

    private func suspendUntilPermitted(waiterID: UUID) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            enum Action {
                case resume
                case cancel
                case queued
            }
            let (action, satisfiedObservers): (Action, [CheckedContinuation<Void, Never>]) = state.withLock { current in
                if Task.isCancelled {
                    return (.cancel, [])
                }
                if current.active < limit {
                    current.active += 1
                    return (.resume, [])
                }
                current.waiters.append(Waiter(id: waiterID, continuation: continuation))
                let waiterCount = current.waiters.count
                var ready: [CheckedContinuation<Void, Never>] = []
                current.waiterObservers.removeAll { observer in
                    if observer.minCount <= waiterCount {
                        ready.append(observer.continuation)
                        return true
                    }
                    return false
                }
                return (.queued, ready)
            }
            for observer in satisfiedObservers {
                observer.resume()
            }
            switch action {
            case .resume:
                continuation.resume()
            case .cancel:
                continuation.resume(throwing: CancellationError())
            case .queued:
                break
            }
        }
    }

    private func cancelWaiter(id: UUID) {
        let cancelled = state.withLock { current -> CheckedContinuation<Void, any Error>? in
            guard let index = current.waiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return current.waiters.remove(at: index).continuation
        }
        cancelled?.resume(throwing: CancellationError())
    }

    private func release() {
        let next = state.withLock { current -> CheckedContinuation<Void, any Error>? in
            if !current.waiters.isEmpty {
                return current.waiters.removeFirst().continuation
            }
            current.active = max(0, current.active - 1)
            return nil
        }
        next?.resume()
    }
}

struct LoopbackNetworkTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool {
        true
    }

    func provideScope(
        for _: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        guard testCase != nil else {
            try await function()
            return
        }
        try await LoopbackNetworkConcurrencyGate.shared.withPermit(function)
    }
}

extension Trait where Self == LoopbackNetworkTrait {
    static var loopbackNetwork: Self {
        Self()
    }
}

private final class PermitSignalBox: Sendable {
    private struct State {
        var entered = false
        var released = false
        var enteredWaiter: CheckedContinuation<Void, Never>?
        var releaseWaiter: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    func enterAndWaitUntilReleased() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let outcome = state.withLock { current -> (CheckedContinuation<Void, Never>?, Bool) in
                current.entered = true
                let pending = current.enteredWaiter
                current.enteredWaiter = nil
                if current.released {
                    return (pending, true)
                }
                current.releaseWaiter = continuation
                return (pending, false)
            }
            outcome.0?.resume()
            if outcome.1 {
                continuation.resume()
            }
        }
    }

    func waitUntilEntered() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let alreadyEntered = state.withLock { current -> Bool in
                if current.entered { return true }
                current.enteredWaiter = continuation
                return false
            }
            if alreadyEntered {
                continuation.resume()
            }
        }
    }

    func release() {
        let waiter = state.withLock { current -> CheckedContinuation<Void, Never>? in
            current.released = true
            let pending = current.releaseWaiter
            current.releaseWaiter = nil
            return pending
        }
        waiter?.resume()
    }
}

@Suite("Loopback Network Concurrency Gate")
struct LoopbackNetworkConcurrencyGateTests {
    @Test("Concurrency gate bounds active permits and restores permit after thrown error")
    func concurrencyGateBoundsActivePermitsAndRestoresOnError() async throws {
        struct ProbeError: Error {}
        let gate = LoopbackNetworkConcurrencyGate(limit: 2)
        let firstSignal = PermitSignalBox()
        let secondSignal = PermitSignalBox()
        let active = Mutex(0)
        let maxObserved = Mutex(0)
        let completed = Mutex(0)

        let runTracked: @Sendable (@escaping @Sendable () async throws -> Void) async throws -> Void = { body in
            try await gate.withPermit {
                let current = active.withLock { value -> Int in
                    value += 1
                    return value
                }
                maxObserved.withLock { if current > $0 { $0 = current } }
                defer { active.withLock { $0 -= 1 } }
                try await body()
            }
        }

        let holder1 = Task {
            try await runTracked {
                await firstSignal.enterAndWaitUntilReleased()
                completed.withLock { $0 += 1 }
            }
        }
        let holder2 = Task {
            try await runTracked {
                await secondSignal.enterAndWaitUntilReleased()
                completed.withLock { $0 += 1 }
            }
        }
        await firstSignal.waitUntilEntered()
        await secondSignal.waitUntilEntered()
        #expect(active.withLock { $0 } == 2)
        #expect(gate.activeCount == 2)

        let failingWaiter = Task { try await runTracked { throw ProbeError() } }
        let trailingWaiter = Task { try await runTracked { completed.withLock { $0 += 1 } } }
        await gate.waitUntilWaiterCount(atLeast: 2)
        #expect(active.withLock { $0 } == 2)
        #expect(gate.queuedWaiterCount == 2)

        firstSignal.release()
        secondSignal.release()
        try await holder1.value
        try await holder2.value
        await #expect(throws: ProbeError.self) { try await failingWaiter.value }
        try await trailingWaiter.value

        #expect(completed.withLock { $0 } == 3)
        #expect(active.withLock { $0 } == 0)
        #expect(maxObserved.withLock { $0 } == 2)
        #expect(gate.activeCount == 0)
        #expect(gate.queuedWaiterCount == 0)
        #expect(try await gate.withPermit { true } == true)
    }

    @Test("Cancelled waiter leaves permit available for later callers")
    func cancelledWaiterPreservesPermits() async throws {
        let gate = LoopbackNetworkConcurrencyGate(limit: 1)
        let signal = PermitSignalBox()
        let holder = Task {
            try await gate.withPermit {
                await signal.enterAndWaitUntilReleased()
            }
        }
        await signal.waitUntilEntered()
        let waiter = Task {
            try await gate.withPermit {}
        }
        await gate.waitUntilWaiterCount(atLeast: 1)
        #expect(gate.queuedWaiterCount == 1)
        waiter.cancel()
        await #expect(throws: CancellationError.self) {
            try await waiter.value
        }
        #expect(gate.queuedWaiterCount == 0)
        signal.release()
        try await holder.value
        #expect(try await gate.withPermit { true } == true)
        #expect(gate.activeCount == 0)
    }

    @Test("Loopback network trait holds a shared permit during test execution", .loopbackNetwork)
    func loopbackNetworkTraitAcquiresSharedPermit() {
        #expect(LoopbackNetworkConcurrencyGate.shared.activeCount == 1)
    }
}
