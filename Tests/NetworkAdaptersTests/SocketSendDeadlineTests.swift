import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Socket send deadline under cancellation")
struct SocketSendDeadlineTests {
    @Test("A send that the socket took succeeds when its task is cancelled before the result returns")
    func takenSendSucceedsAfterLateCancellation() async throws {
        let gate = SendGate()
        let sender = Task {
            try await sendWithSocketDeadline(deadlineFromNow(seconds: 30), lifetime: CompositeSocketLifetime()) {
                await gate.holdUntilOpened()
            }
        }
        await gate.waitUntilHeld()
        sender.cancel()
        await gate.open()
        try await sender.value
    }

    @Test("A send that the socket did not take fails with connectionClosed when its task is cancelled")
    func untakenSendFailsAfterCancellation() async {
        let gate = SendGate()
        let sender = Task {
            try await sendWithSocketDeadline(deadlineFromNow(seconds: 30), lifetime: CompositeSocketLifetime()) {
                await gate.holdUntilOpened()
                try Task.checkCancellation()
            }
        }
        await gate.waitUntilHeld()
        sender.cancel()
        await gate.open()
        await #expect(throws: NetworkAdapterError.connectionClosed) {
            try await sender.value
        }
    }

    @Test("S25: Timeout callback cancelling the caller still reports requestTimedOut when timer wins")
    func timeoutCallbackCancellingCallerStillReportsRequestTimedOut() async {
        let startGate = SendGate()
        let gate = SendGate()
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: {
            Task {
                try? await Task.sleep(for: .milliseconds(25))
                await gate.open()
            }
        })
        let taskHandle = Mutex<Task<Void, Error>?>(nil)
        let didCancelSender = Mutex(false)
        let sender = Task {
            await startGate.holdUntilOpened()
            try await sendWithSocketDeadline(
                deadlineFromNow(seconds: 0.03),
                lifetime: lifetime,
                onTimeout: {
                    if let task = taskHandle.withLock({ $0 }) {
                        task.cancel()
                        didCancelSender.withLock { $0 = true }
                    }
                },
                send: {
                    await gate.holdUntilOpened()
                    throw NetworkAdapterError.connectionClosed
                }
            )
        }
        taskHandle.withLock { $0 = sender }
        await startGate.open()
        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            try await sender.value
        }
        #expect(didCancelSender.withLock { $0 })
    }
}

private actor SendGate {
    private var isHeld = false
    private var isOpen = false
    private var openWaiter: CheckedContinuation<Void, Never>?
    private var heldWaiter: CheckedContinuation<Void, Never>?

    func holdUntilOpened() async {
        isHeld = true
        heldWaiter?.resume()
        heldWaiter = nil
        guard !isOpen else {
            return
        }
        await withCheckedContinuation { openWaiter = $0 }
    }

    func waitUntilHeld() async {
        guard !isHeld else {
            return
        }
        await withCheckedContinuation { heldWaiter = $0 }
    }

    func open() {
        isOpen = true
        openWaiter?.resume()
        openWaiter = nil
    }
}
