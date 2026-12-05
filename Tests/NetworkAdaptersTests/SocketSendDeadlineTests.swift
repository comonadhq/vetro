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
