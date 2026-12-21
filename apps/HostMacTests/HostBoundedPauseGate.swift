import Foundation
import Synchronization

final class HostBoundedPauseGate: Sendable {
    private struct EnterWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private struct ReleaseWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var entered = false
        var released = false
        var enterWaiters: [EnterWaiter] = []
        var releaseWaiters: [ReleaseWaiter] = []
    }

    private let state = Mutex(State())

    func pauseOnce() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let result = state.withLock { state -> ([EnterWaiter], Bool) in
                    state.entered = true
                    let enterWaiters = state.enterWaiters
                    state.enterWaiters.removeAll()
                    if state.released || Task.isCancelled {
                        return (enterWaiters, true)
                    }
                    state.releaseWaiters.append(ReleaseWaiter(id: id, continuation: continuation))
                    return (enterWaiters, false)
                }
                for waiter in result.0 {
                    waiter.continuation.resume(returning: true)
                }
                if result.1 {
                    continuation.resume()
                }
            }
        } onCancel: {
            let cancelled = state.withLock { state -> ReleaseWaiter? in
                guard let index = state.releaseWaiters.firstIndex(where: { $0.id == id }) else {
                    return nil
                }
                return state.releaseWaiters.remove(at: index)
            }
            cancelled?.continuation.resume()
        }
    }

    func waitUntilEntered(timeout: Duration = .seconds(2)) async -> Bool {
        let id = UUID()
        let timerBox = Mutex<Task<Void, Never>?>(nil)
        let entered = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                let immediate = state.withLock { state -> Bool? in
                    if state.entered {
                        return true
                    }
                    if state.released || Task.isCancelled {
                        return false
                    }
                    state.enterWaiters.append(EnterWaiter(id: id, continuation: continuation))
                    return nil
                }
                if let immediate {
                    continuation.resume(returning: immediate)
                    return
                }
                let timer = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    self?.completeEnterWaiter(id: id, entered: false)
                }
                timerBox.withLock { $0 = timer }
            }
        } onCancel: {
            timerBox.withLock { $0 }?.cancel()
            self.completeEnterWaiter(id: id, entered: false)
        }
        timerBox.withLock { $0 }?.cancel()
        return entered
    }

    func release() {
        let waiters = state.withLock { state -> ([EnterWaiter], [ReleaseWaiter]) in
            state.released = true
            let enterWaiters = state.enterWaiters
            let releaseWaiters = state.releaseWaiters
            state.enterWaiters.removeAll()
            state.releaseWaiters.removeAll()
            return (enterWaiters, releaseWaiters)
        }
        for waiter in waiters.0 {
            waiter.continuation.resume(returning: false)
        }
        for waiter in waiters.1 {
            waiter.continuation.resume()
        }
    }

    func releasingOnExit(
        isolation _: isolated (any Actor)? = #isolation,
        _ body: () async throws -> Void
    ) async throws {
        do {
            try await withTaskCancellationHandler {
                try await body()
            } onCancel: {
                self.release()
            }
            release()
        } catch {
            release()
            throw error
        }
    }

    private func completeEnterWaiter(id: UUID, entered: Bool) {
        let waiter = state.withLock { state -> EnterWaiter? in
            guard let index = state.enterWaiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return state.enterWaiters.remove(at: index)
        }
        waiter?.continuation.resume(returning: entered)
    }
}
