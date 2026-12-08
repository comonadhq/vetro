import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite(
    "Noise-Authenticated Rejection vs Unverified Plaintext Spoofing",
    .serialized,
    .timeLimit(.minutes(1))
)
struct AuthenticatedRejectionTests {
    @Test("Spoofed plaintext QUIC unauthorizedPeer stays route-scoped while healthy fallback wins")
    func spoofedPlaintextQuicUnauthorizedPeerDoesNotAbortFailover() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let realServer = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let realPort = try await realServer.listen(port: 0)
        defer { Task { await realServer.stop() } }

        let spoofed = try await startSpoofedPlaintextQuicRejector(code: .unauthorizedPeer)
        defer { spoofed.cancel() }

        let routes: [TransportRoute] = try [
            .localNetwork(host: "127.0.0.1", port: spoofed.port),
            .tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net"))
        ]
        var planner = try FailoverPlanner(routes: routes)
        let schedule = try ScheduledRouteProbe.schedule(
            for: planner.nextCycle(),
            staggerOverride: .milliseconds(15),
            perRouteTimeout: .seconds(2)
        )
        let outcome = await OrderedRouteProbe.preferred(schedule) { scheduled throws(NetworkAdapterError) -> Int in
            let port: UInt16 = switch scheduled.route {
            case let .localNetwork(_, lanPort):
                lanPort
            case .tailnet:
                realPort
            case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                throw .connectionFailed("unexpected route")
            }
            return try await ClientQuicTransport(clientStaticKey: clientKey)
                .probe(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey, timeoutSeconds: 2.0).latencyMs
        }
        guard case let .selected(index, _, _) = outcome else {
            Issue.record("Expected healthy fallback route 1 to win, got \(outcome)")
            return
        }
        #expect(index == 1)
    }

    @Test("Spoofed plaintext Dual-WSS unauthorizedPeer stays route-scoped while healthy fallback wins")
    func spoofedPlaintextDualWSSUnauthorizedPeerDoesNotAbortFailover() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let realServer = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: nil)
        )
        let realPort = try await realServer.listen(port: 0)
        defer { Task { await realServer.stop() } }

        let spoofed = try await startSpoofedPlaintextWSSRejector(code: .unauthorizedPeer)
        defer { spoofed.cancel() }

        let routes: [TransportRoute] = [
            .cloudflareNamedTunnel(hostname: "spoofed.example.com"),
            .cloudflareQuickTunnel(hostname: "real.trycloudflare.com")
        ]
        var planner = try FailoverPlanner(routes: routes)
        let schedule = try ScheduledRouteProbe.schedule(
            for: planner.nextCycle(),
            staggerOverride: .milliseconds(15),
            perRouteTimeout: .seconds(2)
        )
        let outcome = await OrderedRouteProbe.preferred(schedule) { scheduled throws(NetworkAdapterError) -> Int in
            let targetPort = scheduled.route == routes[0] ? spoofed.port : realPort
            let endpoint = try DualWebSocketEndpoint(loopbackPort: targetPort)
            return try await ClientDualWebSocketTransport(clientStaticKey: clientKey)
                .probe(endpoint: endpoint, hostPublicKey: hostKey.publicKey, timeoutSeconds: 2.0).latencyMs
        }
        guard case let .selected(index, _, _) = outcome else {
            Issue.record("Expected healthy fallback Dual-WSS route 1 to win, got \(outcome)")
            return
        }
        #expect(index == 1)
    }

    @Test("Noise-authenticated unauthorizedPeer from real pinned Host stops failover across all routes")
    func authenticatedUnauthorizedPeerFromPinnedHostStopsFailover() async throws {
        let hostKey = NoisePrivateKey()
        let revokedClientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let quicServer = HostQuicServer(arbiter: arbiter)
        let wssServer = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let quicPort = try await quicServer.listen(port: 0)
        let wssPort = try await wssServer.listen(port: 0)
        defer {
            Task {
                await quicServer.stop()
                await wssServer.stop()
            }
        }

        let quicTransport = ClientQuicTransport(clientStaticKey: revokedClientKey)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await quicTransport.probe(
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 2.0
            )
        }

        let wssTransport = ClientDualWebSocketTransport(clientStaticKey: revokedClientKey)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await wssTransport.probe(
                endpoint: endpoint,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 2.0
            )
        }
    }

    @Test("Dual-WSS revocation during deferred media attach returns authenticated unauthorizedPeer")
    func dualWSSRevocationDuringDeferredMediaAttachReturnsUnauthorizedPeer() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        await arbiter.setReadyDeliverySender { channel, readyBytes throws(NetworkAdapterError) in
            try await channel.sendHandshakeBytes(readyBytes)
            try? await arbiter.revokePeer(publicKey: clientKey.publicKey)
        }
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        do {
            _ = try await client.connect(
                endpoint: endpoint,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 2.0
            )
            Issue.record("Expected Dual-WSS connect to reject with authenticated unauthorizedPeer")
        } catch {
            #expect(error == .unauthorizedPeer)
            #expect(OrderedRouteProbe.defaultHostWideTerminal(error))
        }
    }

    @Test("Dual-WSS revocation while media-ready ACK is suspended delivers authenticated revokeSession")
    func dualWSSRevocationDuringSuspendedMediaReadyAckDeliversRevokeSession() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        await server.setMediaReadySendHook {
            try? await arbiter.revokePeer(publicKey: clientKey.publicKey, reason: .peerRevoked)
        }
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        do {
            _ = try await client.connect(
                endpoint: endpoint,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 2.0
            )
            let hello = try WireFrame(
                channel: .control,
                payload: ControlMessage.hello(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "iPhone",
                    supportsHEVC: true
                ).encode()
            )
            try? await client.sendFrame(hello)
            let frame = try await client.receiveFrame()
            let message = try ControlMessage.decode(frame.payload)
            #expect(message == .revokeSession(reason: .peerRevoked))
        } catch let error as NetworkAdapterError {
            #expect(error == .unauthorizedPeer)
            #expect(OrderedRouteProbe.defaultHostWideTerminal(error))
        }
    }

    @Test("Dual-WSS revocation when media-ready ACK fails still returns authenticated unauthorizedPeer")
    func dualWSSRevocationWhenMediaReadyAckFailsReturnsUnauthorizedPeer() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        await server.setMediaReadySendHook { () async throws(NetworkAdapterError) in
            try? await arbiter.revokePeer(publicKey: clientKey.publicKey, reason: .peerRevoked)
            throw .connectionClosed
        }
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        do {
            _ = try await client.connect(
                endpoint: endpoint,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 2.0
            )
            Issue.record("Expected Dual-WSS connect to throw authenticated unauthorizedPeer")
        } catch {
            #expect(error == .unauthorizedPeer)
            #expect(OrderedRouteProbe.defaultHostWideTerminal(error))
        }
    }

    @Test("Dual-WSS revocation when media-ready ACK times out still returns authenticated unauthorizedPeer")
    func dualWSSRevocationWhenMediaReadyAckTimesOutReturnsUnauthorizedPeer() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        actor HookState {
            private(set) var entered = false

            func markEntered() {
                entered = true
            }
        }
        let hookState = HookState()
        await server.setMediaReadySendHook { () async throws(NetworkAdapterError) in
            await hookState.markEntered()
            try? await arbiter.revokePeer(publicKey: clientKey.publicKey, reason: .peerRevoked)
            try? await Task.sleep(for: .seconds(3))
        }
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        do {
            _ = try await client.connect(
                endpoint: endpoint,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 1.5
            )
            Issue.record("Expected Dual-WSS connect timeout with revocation to throw authenticated unauthorizedPeer")
        } catch {
            #expect(await hookState.entered)
            #expect(error == .unauthorizedPeer)
            #expect(OrderedRouteProbe.defaultHostWideTerminal(error))
        }
    }
}

private extension AuthenticatedRejectionTests {
    struct SpoofedListener {
        let port: UInt16
        let listener: NWListener

        func cancel() {
            listener.cancel()
        }
    }

    func startSpoofedPlaintextQuicRejector(code: HandshakeRejectionCode) async throws -> SpoofedListener {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.spoof-quic")
        let params = try makeHostQuicParameters()
        let listener = try NWListener(using: params, on: .any)
        let rejectBytes = try HandshakeServerResponse.rejected(code).encode()
        listener.newConnectionHandler = { connection in
            Task {
                try? await waitUntilConnectionReady(connection, queue: queue)
                let channel = QuicStreamChannel(connection: connection)
                _ = try? await channel.readExact(count: 3)
                try? await channel.sendRaw(rejectBytes)
                await channel.close()
            }
        }
        let port = try await startListenerAndAwaitPort(listener, queue: queue)
        return SpoofedListener(port: port, listener: listener)
    }

    func startSpoofedPlaintextWSSRejector(code: HandshakeRejectionCode) async throws -> SpoofedListener {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.spoof-wss")
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        let listener = try NWListener(using: params, on: .any)
        let rejectBytes = try HandshakeServerResponse.rejected(code).encode()
        listener.newConnectionHandler = { connection in
            Task {
                try? await waitUntilConnectionReady(connection, queue: queue)
                let stream = LoopbackWebSocketStream(connection: connection, queue: queue)
                if let req = try? await stream.readHTTPRequest(), let key = req.webSocketKey {
                    try? await stream.sendRawBytes(WebSocketHTTPCodec.acceptResponse(forKey: key))
                    _ = try? await stream.readBinaryMessage()
                    try? await stream.sendBinaryMessage(rejectBytes)
                }
                await stream.close()
            }
        }
        let port = try await startListenerAndAwaitPort(listener, queue: queue)
        return SpoofedListener(port: port, listener: listener)
    }

    @Test("Arbiter sleep guard rejects pre-hello, disarmed, and preempted Sessions atomically")
    func arbiterSleepGuardRejectsPreHelloDisarmedAndPreemptedSessions() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore, defaultInputEnabled: true)
        let negotiated = Mutex<Set<UUID>>([])
        await arbiter.setFrameHandler { sessionID, action, _ in
            if case .acceptControl(.hello) = action { negotiated.withLock { _ = $0.insert(sessionID) } }
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let first = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await arbiter.activeSessionID)
        let calls = Mutex(0)
        let runSleep: @Sendable () -> Bool = { calls.withLock { $0 += 1 }
            return true
        }

        #expect(await arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { runSleep() }
        ) == .sessionUnavailable)

        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(firstID, in: { negotiated.withLock { $0.contains(firstID) } })

        #expect(await arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { nil }
        ) == .hostDisarmed)

        let second = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await second.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await second.close() } }
        let secondID = try #require(await arbiter.activeSessionID)
        #expect(secondID != firstID)
        try await second.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(secondID, in: { negotiated.withLock { $0.contains(secondID) } })

        #expect(await arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { runSleep() }
        ) == .sessionUnavailable)
        #expect(calls.withLock { $0 } == 0)
        #expect(await arbiter.tryPerformSleepForActiveSession(
            sessionID: secondID, performIfAuthorized: { runSleep() }
        ) == .sleepAccepted)
        #expect(calls.withLock { $0 } == 1)
    }

    private func awaitNegotiatedSession(_: UUID, in check: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !check(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(check())
    }
}
