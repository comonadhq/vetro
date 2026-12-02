import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Dual-WSS Control FIFO Ordering, Production Heartbeat Budget, and Revocation Preservation")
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
        let sessionID = try #require(await arbiter.activeSessionID)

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

    @Test("Production default heartbeat policy closes silent control drop and stalled writes within 3 seconds")
    func productionDefaultHeartbeatExpiresWithinThreeSecondsEvenUnderStalledWrite() async throws {
        try await assertDefaultPolicyTeardownUnder3Seconds(stallControlWrite: false)
        try await assertDefaultPolicyTeardownUnder3Seconds(stallControlWrite: true)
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
        let sessionID = try #require(await arbiter.activeSessionID)

        let revokePayload = try ControlMessage.revokeSession(reason: "owner revoked").encode()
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
        #expect(try ControlMessage.decode(received.payload) == .revokeSession(reason: "owner revoked"))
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
        let fastHeartbeat = ControlHeartbeatPolicy(interval: .milliseconds(80), timeout: .milliseconds(180))
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: fastHeartbeat)
        await arbiter.setFrameHandler { sessionID, action, host in
            guard case .acceptControl(.hello) = action else {
                return
            }
            try? await Task.sleep(for: .milliseconds(380))
            let welcome = ControlMessage.welcome(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: "Studio Mac",
                displays: [DisplayDescriptor(id: 1, name: "Main", width: 640, height: 360, scaleFactor: 1)],
                inputEnabled: true
            )
            if let payload = try? welcome.encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        }
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: fastHeartbeat)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
        )
        defer { Task { await client.close() } }

        let helloPayload = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion,
            deviceName: "iPhone",
            supportsHEVC: true
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: helloPayload))
        let reply = try await client.receiveFrame()
        let decoded = try ControlMessage.decode(reply.payload)
        guard case let .welcome(_, hostName, _, _) = decoded else {
            Issue.record("Expected .welcome after slow handler, got \(decoded)")
            return
        }
        #expect(hostName == "Studio Mac")
        #expect(await arbiter.activeSessionID != nil)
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

    func assertDefaultPolicyTeardownUnder3Seconds(stallControlWrite: Bool) async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = try await makeArbiter(hostKey: hostKey, clientKey: clientKey, heartbeat: .default)
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .default)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
        )
        defer { Task { await client.close() } }

        let startedAt = ContinuousClock.now
        if stallControlWrite {
            await arbiter.setControlWriteInterceptorForTesting { _, _ throws(NetworkAdapterError) in
                try? await Task.sleep(for: .seconds(6))
                throw .requestTimedOut
            }
            await client.setControlWriteInterceptorForTesting { _, _ throws(NetworkAdapterError) in
                try? await Task.sleep(for: .seconds(6))
                throw .requestTimedOut
            }
        } else {
            await client.setDropOutboundHeartbeatPongsForTesting(true)
        }

        let deadline = startedAt + .milliseconds(2850)
        var tornDown = false
        while ContinuousClock.now < deadline {
            let active = await arbiter.activeSessionID
            let openLanes = await client.hasOpenLanes
            if active == nil, !openLanes {
                tornDown = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(tornDown == true)
        #expect(ContinuousClock.now - startedAt < .seconds(3))
    }

    func waitForCondition(
        timeout: Duration,
        interval: Duration = .milliseconds(5),
        condition: () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: interval)
        }
        return await condition()
    }
}
