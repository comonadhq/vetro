import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite(
    "Dual-WSS Control FIFO Ordering, Production Heartbeat Budget, and Revocation Preservation",
    .loopbackNetwork,
    .serialized,
    .timeLimit(.minutes(1))
)
struct DualWebSocketReliabilityTests {
    @Test("Overlapping control and heartbeat sends preserve strict Noise nonce FIFO order on both peers")
    func overlappingControlAndHeartbeatSendsPreserveNonceFIFOOrder() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let heartbeat = ControlHeartbeatPolicy(interval: .milliseconds(25), timeout: .seconds(2))
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: heartbeat)
        let receivedHostPings = Mutex<[UInt64]>([])
        await arbiter.setFrameHandler { _, action, _ in
            if case let .acceptControl(.ping(tag)) = action {
                receivedHostPings.withLock { $0.append(tag) }
            }
        }
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: heartbeat)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
        )
        defer { Task { await client.close() } }
        let sessionID = try #require(await arbiter.waitForActiveSessionID())

        await installFirstWriteDelay(on: client, delay: .milliseconds(45))
        await installFirstWriteDelay(on: arbiter, delay: .milliseconds(45))

        try await withThrowingTaskGroup(of: Void.self) { group in
            for tag in UInt64(1) ... UInt64(6) {
                group.addTask {
                    let payload = try ControlMessage.ping(timestampMs: tag).encode()
                    try await client.sendFrame(WireFrame(channel: .control, payload: payload))
                }
                group.addTask {
                    let payload = try ControlMessage.pong(timestampMs: tag).encode()
                    try await arbiter.sendFrame(WireFrame(channel: .control, payload: payload), forSession: sessionID)
                }
            }
            try await group.waitForAll()
        }

        var clientReceivedPongs: Set<UInt64> = []
        for _ in 0 ..< 6 {
            let frame = try await client.receiveFrame()
            if case let .pong(tag) = try ControlMessage.decode(frame.payload) {
                clientReceivedPongs.insert(tag)
            }
        }
        let allHostPingsReceived = await waitForCondition(timeout: .seconds(2)) {
            Set(receivedHostPings.withLock { $0 }) == Set(1 ... 6)
        }
        #expect(allHostPingsReceived)
        #expect(clientReceivedPongs == Set(1 ... 6))
        #expect(Set(receivedHostPings.withLock { $0 }) == Set(1 ... 6))
        #expect(await arbiter.activeSessionID == sessionID)
    }

    @Test("Production default heartbeat policy tears down a silent control drop and stalled control writes")
    func productionDefaultHeartbeatTearsDownSilentDropAndStalledWrites() async throws {
        try await assertDefaultPolicyTearsDown(stallControlWrites: false)
        try await assertDefaultPolicyTearsDown(stallControlWrites: true)
    }

    @Test("Media-lane failure preserves already-received authenticated revokeSession frame")
    func mediaLaneFailurePreservesQueuedAuthenticatedRevokeSession() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: .disabled)
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .disabled)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }
        let sessionID = try #require(await arbiter.waitForActiveSessionID())

        let revokePayload = try ControlMessage.revokeSession(reason: .peerRevoked).encode()
        try await arbiter.sendFrame(WireFrame(channel: .control, payload: revokePayload), forSession: sessionID)
        let revokeQueued = await waitForCondition(timeout: .seconds(2)) {
            await client.queuedControlFrameCount == 1
        }
        #expect(revokeQueued)

        await client.cancelMediaLaneForTesting()
        let lanesClosed = await waitForCondition(timeout: .seconds(2)) {
            await !client.hasOpenLanes
        }
        #expect(lanesClosed)

        let received = try await client.receiveFrame()
        #expect(received.channel == .control)
        #expect(try ControlMessage.decode(received.payload) == .revokeSession(reason: .peerRevoked))
    }

    @Test("Dual-WSS probe enforces one overall deadline across multi-phase handshake steps")
    func dualWSSProbeEnforcesSingleOverallDeadlineAcrossPhases() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: .disabled)
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        await server.setMediaRegistrationHook {
            try? await Task.sleep(for: .milliseconds(140))
        }
        await server.setMediaReadySendHook { () async throws(NetworkAdapterError) in
            try? await Task.sleep(for: .milliseconds(140))
        }
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .disabled)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        let startedAt = ContinuousClock.now
        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            _ = try await client.connect(
                endpoint: endpoint,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 0.20
            )
        }
        #expect(ContinuousClock.now - startedAt < .milliseconds(450))
    }

    @Test("Slow Host frame handler does not starve Dual-WSS heartbeat reception")
    func slowHostFrameHandlerDoesNotStarveDualWSSHeartbeat() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let heartbeat = ControlHeartbeatPolicy(interval: .milliseconds(50), timeout: .seconds(2))
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: heartbeat)
        let helloGate = FrameStallGate()
        let hostWrites = BlockedControlWriteWaiter()
        let clientWrites = BlockedControlWriteWaiter()
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: heartbeat)
        await installBlockedHelloHeartbeatHooks(
            arbiter: arbiter,
            client: client,
            helloGate: helloGate,
            hostWrites: hostWrites,
            clientWrites: clientWrites
        )

        let outcome: Result<Void, any Error>
        do {
            try await withTaskCancellationHandler {
                _ = try await client.connect(
                    endpoint: DualWebSocketEndpoint(loopbackPort: port),
                    hostPublicKey: hostKey.publicKey
                )
                let sessionID = try #require(await arbiter.waitForActiveSessionID())
                let helloPayload = try ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true))
                    .encode()
                try await client.sendFrame(WireFrame(channel: .control, payload: helloPayload))
                try await helloGate.waitUntilEntered()
                try await hostWrites.waitUntil(atLeast: 3)
                try await clientWrites.waitUntil(atLeast: 3)
                let bothMeasuredRTT = await waitForCondition(timeout: .seconds(4)) {
                    await bothMeasuredHeartbeatRTT(client: client, arbiter: arbiter, sessionID: sessionID)
                }
                try Task.checkCancellation()
                #expect(bothMeasuredRTT)
                #expect(await helloGate.isBlocked)
                await helloGate.release()
                let decoded = try await ControlMessage.decode(client.receiveFrame().payload)
                guard case let .welcome(welcomePayload) = decoded else {
                    Issue.record("Expected .welcome after slow handler, got \(decoded)")
                    return
                }
                #expect(welcomePayload.hostName == "Studio Mac")
                #expect(await arbiter.activeSessionID == sessionID)
            } onCancel: {
                Task {
                    await helloGate.release()
                    await client.close()
                }
            }
            outcome = .success(())
        } catch {
            outcome = .failure(error)
        }
        await helloGate.release()
        await client.close()
        await server.stop()
        await arbiter.stopAll()
        try outcome.get()
    }

    @Test("Stalled Host frame handler does not delay disconnect or run queued actions after close")
    func stalledHostFrameHandlerDoesNotBlockDisconnectOrRunQueuedActionsAfterClose() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: .disabled)
        let gate = FrameStallGate()
        let ranQueuedAfterClose = Mutex(false)
        let disconnectedAt = Mutex<ContinuousClock.Instant?>(nil)
        await arbiter.setSessionEventHandler { event in
            if case .disconnected = event {
                disconnectedAt.withLock { $0 = ContinuousClock.now }
            }
        }
        await arbiter.setFrameHandler { _, action, _ in
            switch action {
            case .acceptControl(.selectDisplay):
                await gate.enterAndBlock()
            case .acceptControl(.ping(77)):
                ranQueuedAfterClose.withLock { $0 = true }
            default:
                break
            }
        }
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer {
            Task {
                await gate.release()
                await server.stop()
            }
        }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .disabled)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
        )
        try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        let selectPayload = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 1).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: selectPayload))
        let stalled = await waitForCondition(timeout: .seconds(2)) { await gate.didEnter }
        #expect(stalled)

        let queuedPing = try ControlMessage.ping(timestampMs: 77).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: queuedPing))
        try await Task.sleep(for: .milliseconds(30))

        let closeStartedAt = ContinuousClock.now
        await client.close()
        let gotDisconnect = await waitForCondition(timeout: .milliseconds(800)) {
            disconnectedAt.withLock { $0 != nil }
        }
        #expect(gotDisconnect)
        if let timestamp = disconnectedAt.withLock({ $0 }) {
            #expect(timestamp - closeStartedAt < .milliseconds(800))
        }
        await gate.release()
        try await Task.sleep(for: .milliseconds(40))
        #expect(ranQueuedAfterClose.withLock { $0 } == false)
    }

    @Test("Host frame dispatch queue overflow terminates the session cleanly")
    func hostFrameDispatchQueueOverflowTerminatesSessionCleanly() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: .disabled)
        await arbiter.setMaxPendingFrameActionsForTesting(2)
        let gate = FrameStallGate()
        let disconnected = Mutex(false)
        await arbiter.setSessionEventHandler { event in
            if case .disconnected = event {
                disconnected.withLock { $0 = true }
            }
        }
        await arbiter.setFrameHandler { _, action, _ in
            if case .acceptControl(.selectDisplay) = action {
                await gate.enterAndBlock()
            }
        }
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer {
            Task {
                await gate.release()
                await server.stop()
            }
        }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .disabled)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
        )
        defer { Task { await client.close() } }

        try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        let selectPayload = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 1).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: selectPayload))
        let stalled = await waitForCondition(timeout: .seconds(2)) { await gate.didEnter }
        #expect(stalled)

        for tag in UInt64(1) ... UInt64(5) {
            let payload = try ControlMessage.ping(timestampMs: tag).encode()
            try? await client.sendFrame(WireFrame(channel: .control, payload: payload))
        }

        let terminated = await waitForCondition(timeout: .seconds(2)) {
            let didDisconnect = disconnected.withLock { $0 }
            let active = await arbiter.activeSessionID
            return didDisconnect && active == nil
        }
        #expect(terminated)
    }
}

extension DualWebSocketReliabilityTests {
    @Test("Restored session keeps processing frames when worker dequeues during failed same-key reconnect")
    func restoredSessionKeepsDispatchingAfterFailedSameKeyReconnectRollback() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: .disabled)
        let handlerGate = FrameStallGate()
        let readyGate = FrameStallGate()
        let receivedTags = Mutex<[UInt64]>([])
        await arbiter.setFrameHandler { _, action, _ in
            guard case let .acceptControl(.ping(tag)) = action else { return }
            if tag == 100 {
                await handlerGate.enterAndBlock()
            } else {
                receivedTags.withLock { $0.append(tag) }
            }
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer {
            Task {
                await handlerGate.release()
                await readyGate.release()
                await server.stop()
            }
        }
        let clientA = ClientQuicTransport(clientStaticKey: clientKey)
        defer { Task { await clientA.close() } }
        _ = try await clientA.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        try await sendControlPing(100, on: clientA)
        #expect(await waitForCondition(timeout: .seconds(2)) { await handlerGate.didEnter })
        try await sendControlPing(101, on: clientA)
        try await Task.sleep(for: .milliseconds(30))

        await arbiter.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            await readyGate.enterAndBlock()
            throw .connectionClosed
        }
        let reconnectTask = Task {
            let clientB = ClientQuicTransport(clientStaticKey: clientKey)
            defer { Task { await clientB.close() } }
            return try? await clientB.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }
        #expect(await waitForCondition(timeout: .seconds(2)) { await readyGate.didEnter })
        await handlerGate.release()
        try await Task.sleep(for: .milliseconds(40))
        await readyGate.release()
        _ = await reconnectTask.value

        try await sendControlPing(202, on: clientA)
        let handledAfterRollback = await waitForCondition(timeout: .seconds(1)) {
            receivedTags.withLock { $0.contains(202) }
        }
        #expect(handledAfterRollback)
    }

    private func sendControlPing(_ tag: UInt64, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(
            channel: .control,
            payload: ControlMessage.ping(timestampMs: tag).encode()
        ))
    }
}

private extension DualWebSocketReliabilityTests {
    func makeArbiter(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        heartbeat: ControlHeartbeatPolicy
    ) async throws -> HostSessionArbiter {
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        return HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            controlHeartbeatPolicy: heartbeat
        )
    }

    func installFirstWriteDelay(on client: ClientDualWebSocketTransport, delay: Duration) async {
        let counter = Mutex(0)
        await client.setControlWriteInterceptorForTesting { _, submit throws(NetworkAdapterError) in
            let index = counter.withLock { count -> Int in
                count += 1
                return count
            }
            if index == 1 {
                try? await Task.sleep(for: delay)
            }
            try await submit()
        }
    }

    func installFirstWriteDelay(on arbiter: HostSessionArbiter, delay: Duration) async {
        let counter = Mutex(0)
        await arbiter.setControlWriteInterceptorForTesting { _, submit throws(NetworkAdapterError) in
            let index = counter.withLock { count -> Int in
                count += 1
                return count
            }
            if index == 1 {
                try? await Task.sleep(for: delay)
            }
            try await submit()
        }
    }

    func assertDefaultPolicyTearsDown(stallControlWrites: Bool) async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: .default)
        let (hostDisconnects, hostDisconnect) = AsyncStream<Void>.makeStream()
        await arbiter.setSessionEventHandler { event in
            if case .disconnected = event {
                hostDisconnect.yield()
            }
        }
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        let stalledWrites = FrameStallGate()
        defer {
            Task {
                await stalledWrites.release()
                await server.stop()
            }
        }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .default)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }

        if stallControlWrites {
            await arbiter.setControlWriteInterceptorForTesting { _, _ throws(NetworkAdapterError) in
                await stalledWrites.enterAndBlock()
                throw .requestTimedOut
            }
            await client.setControlWriteInterceptorForTesting { _, _ throws(NetworkAdapterError) in
                await stalledWrites.enterAndBlock()
                throw .requestTimedOut
            }
        } else {
            await client.setDropOutboundHeartbeatPongsForTesting(true)
        }

        while await (try? client.receiveFrame()) != nil {}
        _ = await hostDisconnects.first { _ in true }
        #expect(await arbiter.activeSessionID == nil)
        #expect(await client.hasOpenLanes == false)
    }

    func waitForCondition(
        timeout: Duration,
        interval: Duration = .milliseconds(5),
        condition: () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !Task.isCancelled, ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: interval)
        }
        return await condition()
    }
}
