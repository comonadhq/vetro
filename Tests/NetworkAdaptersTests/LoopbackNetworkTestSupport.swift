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
    }

    private let limit: Int
    private let state = Mutex(State())

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    var activeCount: Int {
        state.withLock { $0.active }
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
            let action = state.withLock { current -> Action in
                if Task.isCancelled {
                    return .cancel
                }
                if current.active < limit {
                    current.active += 1
                    return .resume
                }
                current.waiters.append(Waiter(id: waiterID, continuation: continuation))
                return .queued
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
    func concurrencyGateBoundsActivePermitsAndRestoresOnError() async {
        let gate = LoopbackNetworkConcurrencyGate(limit: 2)
        let active = Mutex(0)
        let maxObserved = Mutex(0)
        let caughtErrors = Mutex(0)

        await withTaskGroup(of: Void.self) { group in
            for index in 0 ..< 8 {
                group.addTask {
                    do {
                        try await gate.withPermit {
                            let current = active.withLock { value -> Int in
                                value += 1
                                return value
                            }
                            maxObserved.withLock { peak in
                                if current > peak { peak = current }
                            }
                            defer { active.withLock { $0 -= 1 } }
                            try await Task.sleep(for: .milliseconds(5))
                            if index == 3 {
                                struct ProbeError: Error {}
                                throw ProbeError()
                            }
                        }
                    } catch {
                        caughtErrors.withLock { $0 += 1 }
                    }
                }
            }
        }
        #expect(caughtErrors.withLock { $0 } == 1)
        #expect(active.withLock { $0 } == 0)
        #expect(maxObserved.withLock { $0 } <= 2)
        #expect(gate.activeCount == 0)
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
        try await Task.sleep(for: .milliseconds(10))
        waiter.cancel()
        await #expect(throws: CancellationError.self) {
            try await waiter.value
        }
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
