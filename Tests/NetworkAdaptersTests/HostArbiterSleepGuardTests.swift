import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Host Arbiter Sleep Guard Tests")
struct HostArbiterSleepGuardTests {
    private final class LockedBox<Value: Sendable>: Sendable {
        private let storage: Mutex<Value>

        init(_ initialValue: Value) {
            storage = Mutex(initialValue)
        }

        func withLock<Result: Sendable>(_ body: (inout Value) -> Result) -> Result {
            storage.withLock { value in body(&value) }
        }
    }

    fileprivate final class Harness: Sendable {
        let hostKey: NoisePrivateKey
        let clientKey: NoisePrivateKey
        let arbiter: HostSessionArbiter
        let server: HostQuicServer
        let port: UInt16
        let negotiated = Mutex<Set<UUID>>([])

        init(
            hostKey: NoisePrivateKey,
            clientKey: NoisePrivateKey,
            arbiter: HostSessionArbiter,
            server: HostQuicServer,
            port: UInt16
        ) {
            self.hostKey = hostKey
            self.clientKey = clientKey
            self.arbiter = arbiter
            self.server = server
            self.port = port
        }
    }

    @Test("Arbiter sleep guard rejects pre-hello, disarmed, and preempted Sessions atomically")
    func arbiterSleepGuardRejectsPreHelloDisarmedAndPreemptedSessions() async throws {
        let h = try await makeHarness()
        defer { Task { await h.server.stop() } }
        let first = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await h.arbiter.activeSessionID)
        let calls = LockedBox(0)
        let runSleep: @Sendable () -> Bool = { calls.withLock { $0 += 1 }
            return true
        }

        #expect(await h.arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { runSleep() }
        ) == .sessionUnavailable)

        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(firstID) } })
        #expect(await h.arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { nil }
        ) == .hostDisarmed)

        let second = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await second.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await second.close() } }
        let secondID = try #require(await h.arbiter.activeSessionID)
        #expect(secondID != firstID)
        try await second.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(secondID) } })
        #expect(await h.arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { runSleep() }
        ) == .sessionUnavailable)
        #expect(calls.withLock { $0 } == 0)
        #expect(await h.arbiter.tryPerformSleepForActiveSession(
            sessionID: secondID, performIfAuthorized: { runSleep() }
        ) == .sleepAccepted)
        #expect(calls.withLock { $0 } == 1)
    }

    @Test("Displaced Session sleep waits for reconnect rollback and returns disarmed refusal instead of unavailable")
    func displacedSessionSleepWaitsForReconnectRollbackAndReturnsDisarmedRefusal() async throws {
        let h = try await makeHarness()
        defer { Task { await h.server.stop() } }
        let first = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await h.arbiter.activeSessionID)
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(firstID) } })

        let refusalID = UUID()
        let refusalFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(
                PowerActionResult(requestID: refusalID, action: .sleep, status: .refusedViewOnly)
            ).encode()
        )
        let rollbackSleepTask = LockedBox<Task<ActiveSessionSleepOutcome, Never>?>(nil)
        let rollbackSendTask = LockedBox<Task<Void, Error>?>(nil)
        await h.arbiter.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            let sleepTask = Task {
                await h.arbiter.tryPerformSleepForActiveSession(sessionID: firstID, performIfAuthorized: { nil })
            }
            let sendTask = Task {
                try await h.arbiter.sendFrameAfterPendingReconnect(refusalFrame, forSession: firstID)
            }
            rollbackSleepTask.withLock { $0 = sleepTask }
            rollbackSendTask.withLock { $0 = sendTask }
            await awaitDisplacementWaiters(count: 2, for: firstID, on: h.arbiter)
            throw .connectionClosed
        }

        let second = ClientQuicTransport(clientStaticKey: h.clientKey)
        defer { Task { await second.close() } }
        _ = try? await second.connect(
            host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey, timeoutSeconds: 1.0
        )
        #expect(await h.arbiter.activeSessionID == firstID)
        let sleepTask = try #require(rollbackSleepTask.withLock { $0 })
        let sendTask = try #require(rollbackSendTask.withLock { $0 })
        #expect(await sleepTask.value == .hostDisarmed)
        try await sendTask.value
        let received = try await runWithTimeout(seconds: 2) { try await first.receiveFrame() }
        #expect(try ControlMessage.decode(received.payload) == .powerActionResult(
            PowerActionResult(requestID: refusalID, action: .sleep, status: .refusedViewOnly)
        ))
        try await assertCommittedReconnectCancelsDisplacedSleep(harness: h, firstID: firstID)
    }

    private func assertCommittedReconnectCancelsDisplacedSleep(
        harness h: Harness,
        firstID: UUID
    ) async throws {
        let sleepCalls = LockedBox(0)
        let commitSleepTask = LockedBox<Task<ActiveSessionSleepOutcome, Never>?>(nil)
        await h.arbiter.setReadyDeliverySender { channel, readyBytes throws(NetworkAdapterError) in
            let task = Task {
                await h.arbiter.tryPerformSleepForActiveSession(
                    sessionID: firstID,
                    performIfAuthorized: { sleepCalls.withLock { $0 += 1 }
                        return true
                    }
                )
            }
            commitSleepTask.withLock { $0 = task }
            await awaitDisplacementWaiters(count: 1, for: firstID, on: h.arbiter)
            try await channel.sendHandshakeBytes(readyBytes)
        }
        let third = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await third.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await third.close() } }
        let task = try #require(commitSleepTask.withLock { $0 })
        #expect(await task.value == .sessionUnavailable)
        #expect(sleepCalls.withLock { $0 } == 0)
    }

    @Test("Control writer survives draining during reconnect displacement and delivers sleep refusal after rollback")
    func controlWriterSurvivesDrainingDuringDisplacementAndDeliversRefusalAfterRollback() async throws {
        let h = try await makeHarness()
        defer { Task { await h.server.stop() } }
        let first = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await h.arbiter.activeSessionID)
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(firstID) } })

        let gate = WriteGate()
        defer { Task { await gate.release() } }
        await h.arbiter.setControlWriteInterceptorForTesting { _, proceed throws(NetworkAdapterError) in
            await gate.waitUntilReleasedIfFirst()
            try await proceed()
        }
        let pingFrame = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 42).encode())
        let firstSendTask = Task { try await h.arbiter.sendFrame(pingFrame, forSession: firstID) }
        #expect(await gate.waitUntilEntered(timeout: .seconds(2)))

        await h.arbiter.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            await gate.release()
            try? await firstSendTask.value
            await awaitDisplacementWaiters(count: 1, for: firstID, on: h.arbiter)
            throw .connectionClosed
        }
        let second = ClientQuicTransport(clientStaticKey: h.clientKey)
        defer { Task { await second.close() } }
        _ = try? await second.connect(
            host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey, timeoutSeconds: 1.0
        )
        #expect(await h.arbiter.activeSessionID == firstID)

        let refusalID = UUID()
        let refusalFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(
                PowerActionResult(requestID: refusalID, action: .sleep, status: .refusedViewOnly)
            ).encode()
        )
        let sentBeforeTimeout = await sendWithinTimeout(
            frame: refusalFrame, sessionID: firstID, on: h.arbiter, timeout: .seconds(1)
        )
        #expect(sentBeforeTimeout)
        if sentBeforeTimeout {
            let receivedFirst = try await runWithTimeout(seconds: 2) { try await first.receiveFrame() }
            #expect(try ControlMessage.decode(receivedFirst.payload) == .ping(timestampMs: 42))
            let receivedSecond = try await runWithTimeout(seconds: 2) { try await first.receiveFrame() }
            #expect(try ControlMessage.decode(receivedSecond.payload) == .powerActionResult(
                PowerActionResult(requestID: refusalID, action: .sleep, status: .refusedViewOnly)
            ))
        }
    }

    @Test("Pre-negotiation care audit callback does not restore replaced connection on resume")
    func preNegotiationCareAuditCallbackDoesNotOverwriteReplacementConnection() async throws {
        let h = try await makeHarness()
        defer { Task { await h.server.stop() } }
        let gate = WriteGate()
        await h.arbiter.setRejectedPreNegotiationCareHandler { _ in
            await gate.waitUntilReleasedIfFirst()
        }

        let first = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await h.arbiter.activeSessionID)

        let preHelloCare = try ControlMessage.listCareApps(requestID: UUID()).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: preHelloCare))
        #expect(await gate.waitUntilEntered(timeout: .seconds(2)))

        let second = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await second.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await second.close() } }
        let secondID = try #require(await h.arbiter.activeSessionID)
        #expect(secondID != firstID)

        await gate.release()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await h.arbiter.activeSessionID == secondID)
    }
}

private extension HostArbiterSleepGuardTests {
    actor WriteGate {
        private var interceptedFirst = false
        private var entered = false
        private var released = false
        private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

        func waitUntilReleasedIfFirst() async {
            guard !interceptedFirst else { return }
            interceptedFirst = true
            entered = true
            if !released {
                await withCheckedContinuation { releaseWaiters.append($0) }
            }
        }

        func waitUntilEntered(timeout: Duration) async -> Bool {
            if entered {
                return true
            }
            let deadline = ContinuousClock.now + timeout
            while !entered, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(5))
            }
            return entered
        }

        func release() {
            released = true
            let waiters = releaseWaiters
            releaseWaiters.removeAll()
            waiters.forEach { $0.resume() }
        }
    }

    func sendWithinTimeout(
        frame: WireFrame,
        sessionID: UUID,
        on arbiter: HostSessionArbiter,
        timeout: Duration
    ) async -> Bool {
        let completed = LockedBox(false)
        let sendTask = Task {
            if await (try? arbiter.sendFrameAfterPendingReconnect(frame, forSession: sessionID)) != nil {
                completed.withLock { $0 = true }
            }
        }
        let deadline = ContinuousClock.now + timeout
        while !completed.withLock({ $0 }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        if !completed.withLock({ $0 }) {
            sendTask.cancel()
            return false
        }
        return true
    }

    func makeHarness() async throws -> Harness {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore, defaultInputEnabled: true)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let harness = Harness(
            hostKey: hostKey,
            clientKey: clientKey,
            arbiter: arbiter,
            server: server,
            port: port
        )
        await arbiter.setFrameHandler { sessionID, action, _ in
            if case .acceptControl(.hello) = action {
                harness.negotiated.withLock { _ = $0.insert(sessionID) }
            }
        }
        return harness
    }

    func awaitDisplacementWaiters(
        count expected: Int,
        for sessionID: UUID,
        on arbiter: HostSessionArbiter,
        timeout: Duration = .seconds(2)
    ) async {
        let deadline = ContinuousClock.now + timeout
        while await arbiter.displacementWaiterCount(for: sessionID) < expected, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let observed = await arbiter.displacementWaiterCount(for: sessionID)
        #expect(observed >= expected)
    }

    func awaitQueuedControlSends(
        count expected: Int,
        for sessionID: UUID,
        on arbiter: HostSessionArbiter
    ) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while await arbiter.queuedControlSendCount(for: sessionID) < expected, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(2))
        }
        #expect(await arbiter.queuedControlSendCount(for: sessionID) >= expected)
    }

    func awaitNegotiatedSession(in check: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !check(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(check())
    }

    @Test("Queued control frame is dropped by Host control writer when authorization revokes before send")
    func queuedControlFrameIsDroppedWhenAuthorizationRevokesBeforeSend() async throws {
        let h = try await makeHarness()
        defer { Task { await h.server.stop() } }
        let client = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await client.close() } }
        let sessionID = try #require(await h.arbiter.activeSessionID)
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(sessionID) } })

        let firstWriteEntered = LockedBox(false)
        let releaseFirstWrite = LockedBox(false)
        let interceptedFirst = LockedBox(false)
        await h.arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            if interceptedFirst.withLock({ let was = $0
                $0 = true
                return !was }) {
                firstWriteEntered.withLock { $0 = true }
                let deadline = ContinuousClock.now + .seconds(3)
                while !releaseFirstWrite.withLock({ $0 }), ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            try await proceed()
        }

        let pingFrame = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 42).encode())
        let firstTask = Task { try await h.arbiter.sendFrame(pingFrame, forSession: sessionID) }
        try await awaitNegotiatedSession(in: { firstWriteEntered.withLock { $0 } })

        let authorized = LockedBox(true)
        let appList = try CareAppList(requestID: UUID(), apps: [], omittedAppCount: 0, didHitTimeLimit: false)
        let listFrame = try WireFrame(channel: .control, payload: ControlMessage.careAppList(appList).encode())
        let auth = makeToggleAuthorization(authorized)
        let listTask = Task {
            try await h.arbiter.sendFrameIfAuthorized(listFrame, forSession: sessionID, authorization: auth)
        }
        await awaitQueuedControlSends(count: 1, for: sessionID, on: h.arbiter)
        authorized.withLock { $0 = false }
        releaseFirstWrite.withLock { $0 = true }

        try await firstTask.value
        #expect(try await listTask.value == false)

        let refusalID = UUID()
        let refusal = try CareActionResult(
            requestID: refusalID,
            previewID: nil,
            action: .listApps,
            status: .refusedViewOnly
        )
        try await h.arbiter.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.careActionResult(refusal).encode()),
            forSession: sessionID
        )
        let msg1 = try await ControlMessage.decode(client.receiveFrame().payload)
        let msg2 = try await ControlMessage.decode(client.receiveFrame().payload)
        #expect(msg1 == .ping(timestampMs: 42))
        #expect(msg2 == .careActionResult(refusal))
    }

    @Test("QUIC transport actor checks care grant right before submit and never transmits revoked frame")
    func socketTaskRevocationBeforeTransportHandoffNeverTransmitsFrame() async throws {
        let h = try await makeHarness()
        defer { Task { await h.server.stop() } }
        let client = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await client.close() } }
        let sessionID = try #require(await h.arbiter.activeSessionID)
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(sessionID) } })

        let interceptorEntered = LockedBox(false)
        let submitGateEntered = LockedBox(0)
        await h.arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            interceptorEntered.withLock { $0 = true }
            try await proceed()
        }

        let appList = try CareAppList(requestID: UUID(), apps: [], omittedAppCount: 0, didHitTimeLimit: false)
        let listFrame = try WireFrame(channel: .control, payload: ControlMessage.careAppList(appList).encode())
        let auth = ControlSendAuthorization(
            isAuthorized: { true },
            performAuthorizedSubmit: { _ in
                #expect(interceptorEntered.withLock { $0 } == true)
                submitGateEntered.withLock { $0 += 1 }
                return false
            }
        )
        let sent = try await h.arbiter.sendFrameIfAuthorized(listFrame, forSession: sessionID, authorization: auth)
        #expect(interceptorEntered.withLock { $0 } == true)
        #expect(submitGateEntered.withLock { $0 } == 1)
        #expect(sent == false)
        #expect(await h.arbiter.activeSessionID == nil)

        var receivedRevokedFrame = false
        if let frame = try? await client.receiveFrame(),
           let message = try? ControlMessage.decode(frame.payload),
           case .careAppList = message {
            receivedRevokedFrame = true
        }
        #expect(!receivedRevokedFrame)
    }

    private func makeToggleAuthorization(_ authorized: LockedBox<Bool>) -> ControlSendAuthorization {
        ControlSendAuthorization(
            isAuthorized: { authorized.withLock { $0 } },
            performAuthorizedSubmit: { submit in
                guard authorized.withLock({ $0 }) else { return false }
                submit()
                return true
            }
        )
    }
}
