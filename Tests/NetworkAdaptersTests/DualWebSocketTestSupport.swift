import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

struct NetworkTestTimeoutError: Error, CustomStringConvertible {
    let label: String

    var description: String {
        "Timed out waiting for \(label)"
    }
}

func waitForNetworkTestCondition(
    timeout: Duration = .seconds(2),
    label: String = "network adapter test condition",
    condition: () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(5))
    }
    throw NetworkTestTimeoutError(label: label)
}

extension HostSessionArbiter {
    func waitForActiveSessionID(timeout: Duration = .seconds(2)) async -> UUID? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let sessionID = activeSessionID {
                return sessionID
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return activeSessionID
    }
}

@discardableResult
func negotiateTestSession(
    on arbiter: HostSessionArbiter,
    send: (WireFrame) async throws -> Void,
    receive: () async throws -> WireFrame
) async throws -> ControlMessage {
    let sessionID = try #require(await arbiter.waitForActiveSessionID())
    let hello = ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true))
    try await send(WireFrame(channel: .control, payload: hello.encode()))
    try await waitForNetworkTestCondition(label: "Host accepts hello") {
        await arbiter.negotiatedFeatures(for: sessionID) == .v1Baseline
    }
    guard case let .active(_, enabled, _) = await arbiter.sessionPhase(for: sessionID) else {
        throw NetworkAdapterError.connectionClosed
    }
    let welcome = ControlMessage.welcome(WelcomePayload(hostName: "Studio", displays: [], inputEnabled: enabled))
    try await arbiter.sendFrame(WireFrame(channel: .control, payload: welcome.encode()), forSession: sessionID)
    let reply = try await receive()
    try #require(try ControlMessage.decode(reply.payload) == welcome)
    return hello
}

actor FrameStallGate {
    private struct EnterWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    private var entered = false
    private var released = false
    private var enterFailure: (any Error)?
    private var blockWaiters: [CheckedContinuation<Void, Never>] = []
    private var enterWaiters: [EnterWaiter] = []

    var didEnter: Bool {
        entered
    }

    var isBlocked: Bool {
        entered && !released
    }

    func enterAndBlock() async {
        entered = true
        let pendingEnter = enterWaiters
        enterWaiters.removeAll()
        pendingEnter.forEach { $0.continuation.resume() }
        if released {
            return
        }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                blockWaiters.append(continuation)
            }
        }
    }

    func waitUntilEntered() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let enterFailure {
                    continuation.resume(throwing: enterFailure)
                    return
                }
                if entered {
                    continuation.resume()
                    return
                }
                enterWaiters.append(EnterWaiter(id: id, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelEnterWaiter(id: id) }
        }
    }

    func failEnterWaiters(_ error: any Error) {
        guard !entered, enterFailure == nil else {
            return
        }
        enterFailure = error
        let pending = enterWaiters
        enterWaiters.removeAll()
        pending.forEach { $0.continuation.resume(throwing: error) }
    }

    func release() {
        released = true
        let pending = blockWaiters
        blockWaiters.removeAll()
        pending.forEach { $0.resume() }
    }

    private func cancelEnterWaiter(id: UUID) {
        guard let index = enterWaiters.firstIndex(where: { $0.id == id }) else {
            return
        }
        let waiter = enterWaiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }
}

final class BlockedControlWriteWaiter: Sendable {
    private struct Waiter {
        let id: UUID
        let target: Int
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var count = 0
        var failure: (any Error)?
        var waiters: [Waiter] = []
    }

    private let state = Mutex(State())

    func recordWrite() {
        let ready = state.withLock { current -> [Waiter] in
            current.count += 1
            let satisfied = current.waiters.filter { current.count >= $0.target }
            current.waiters.removeAll { current.count >= $0.target }
            return satisfied
        }
        ready.forEach { $0.continuation.resume() }
    }

    func fail(_ error: any Error) {
        let pending = state.withLock { current -> [Waiter] in
            guard current.failure == nil else {
                return []
            }
            current.failure = error
            let waiters = current.waiters
            current.waiters.removeAll()
            return waiters
        }
        pending.forEach { $0.continuation.resume(throwing: error) }
    }

    func waitUntil(atLeast target: Int) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let immediate = state.withLock { current -> Result<Void, any Error>? in
                    if Task.isCancelled {
                        return .failure(CancellationError())
                    }
                    if let failure = current.failure {
                        return .failure(failure)
                    }
                    if current.count >= target {
                        return .success(())
                    }
                    current.waiters.append(Waiter(id: id, target: target, continuation: continuation))
                    return nil
                }
                if let immediate {
                    continuation.resume(with: immediate)
                }
            }
        } onCancel: {
            let cancelled = state.withLock { current -> Waiter? in
                guard let index = current.waiters.firstIndex(where: { $0.id == id }) else {
                    return nil
                }
                return current.waiters.remove(at: index)
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
    }
}

func installBlockedHelloHeartbeatHooks(
    arbiter: HostSessionArbiter,
    client: ClientDualWebSocketTransport,
    helloGate: FrameStallGate,
    hostWrites: BlockedControlWriteWaiter,
    clientWrites: BlockedControlWriteWaiter
) async {
    await arbiter.setSessionEventHandler { event in
        if case .disconnected = event {
            Task { await helloGate.failEnterWaiters(NetworkAdapterError.connectionClosed) }
            hostWrites.fail(NetworkAdapterError.connectionClosed)
            clientWrites.fail(NetworkAdapterError.connectionClosed)
        }
    }
    await arbiter.setControlWriteInterceptorForTesting { _, submit throws(NetworkAdapterError) in
        let blockedBefore = await helloGate.isBlocked
        try await submit()
        if blockedBefore, await helloGate.isBlocked {
            hostWrites.recordWrite()
        }
    }
    await client.setControlWriteInterceptorForTesting { _, submit throws(NetworkAdapterError) in
        let blockedBefore = await helloGate.isBlocked
        try await submit()
        if blockedBefore, await helloGate.isBlocked {
            clientWrites.recordWrite()
        }
    }
    await arbiter.setFrameHandler { sessionID, action, host in
        guard case .acceptControl(.hello) = action else {
            return
        }
        await helloGate.enterAndBlock()
        let welcome = ControlMessage.welcome(WelcomePayload(
            hostName: "Studio Mac",
            displays: [DisplayDescriptor(id: 1, name: "Main", width: 640, height: 360, scaleFactor: 1)],
            inputEnabled: true
        ))
        if let payload = try? welcome.encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await host.sendFrame(frame, forSession: sessionID)
        }
    }
}

func bothMeasuredHeartbeatRTT(
    client: ClientDualWebSocketTransport,
    arbiter: HostSessionArbiter,
    sessionID: UUID
) async -> Bool {
    let clientRTT = await client.controlHeartbeat?.latestRTT
    let hostRTT = await arbiter.sessionHeartbeats[sessionID]?.latestRTT
    return clientRTT != nil && hostRTT != nil
}
