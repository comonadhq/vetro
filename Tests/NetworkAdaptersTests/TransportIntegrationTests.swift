import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("TransportIntegration Tailscale Whois Gate and Connection Check", .loopbackNetwork)
struct TransportIntegrationTests {
    @Test(
        "HostQuicServer enforces Tailscale whois policy before Noise auth and skips LAN [control:ts-whois-policy-gate]"
    )
    func hostQuicServerEnforcesTailscaleWhoisBeforeNoiseHandshake() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let fakeVerifier = StubTailnetPeerVerifier(
            whoisByAddress: [
                "100.80.12.99": .success(
                    TailscalePeerIdentity(nodeID: "n-denied", loginName: "intruder@example.com", isOnline: true)
                ),
                "100.80.12.10": .success(
                    TailscalePeerIdentity(nodeID: "n-ok", loginName: "alex@example.com", isOnline: true)
                )
            ]
        )
        let connectedKinds = Mutex<[PeerTransportKind]>([])
        let relay = makeTailnetRelayHost(
            hostKey: hostKey,
            peerStore: peerStore,
            verifier: fakeVerifier,
            policy: .allowedLogins(["alex@example.com"]),
            peerAddress: "::ffff:100.80.12.99"
        )
        let lanServer = HostQuicServer(
            arbiter: relay.arbiter,
            configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true),
            remoteAddressExtractor: { _ in "192.168.1.25" }
        )
        await relay.arbiter.setSessionEventHandler { event in
            if case let .connected(session) = event {
                connectedKinds.withLock { $0.append(session.transportKind) }
            }
        }
        let relayPort = try await relay.server.listen()
        let lanPort = try await lanServer.listen()
        defer { Task { await relay.stop(with: lanServer) } }

        let ticket = await relay.arbiter.beginPairing(mode: .qrCode)
        let denied = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
        try await expectRejectedTailscalePairing(relayPort, hostKey.publicKey, ticket.preSharedKey, denied)
        #expect(try await peerStore.loadPeers().isEmpty)
        #expect(await fakeVerifier.whoisCallCount == 1)

        relay.driver.reassignRelaySources(everyLoopbackPort(from: "100.80.12.10"))
        let authorizedClient = ClientQuicTransport()
        _ = try await authorizedClient.pair(
            host: "127.0.0.1",
            port: relayPort,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        #expect(try await peerStore.loadPeers().count == 1)
        try await waitForNetworkTestCondition(label: "tailscale") { connectedKinds.withLock { $0.count >= 1 } }
        #expect(connectedKinds.withLock { $0.last } == .tailscaleDirect)
        await authorizedClient.close()

        let whoisBeforeLAN = await fakeVerifier.whoisCallCount
        _ = try await authorizedClient.connect(host: "127.0.0.1", port: lanPort, hostPublicKey: hostKey.publicKey)
        #expect(await fakeVerifier.whoisCallCount == whoisBeforeLAN)
        try await waitForNetworkTestCondition(label: "LAN") { connectedKinds.withLock { $0.count >= 2 } }
        #expect(connectedKinds.withLock { $0.last } == .localNetwork)
        await authorizedClient.close()
    }

    @Test("ConnectionCheckEngine probes routes without preempting active session [control:client-connection-check]")
    func connectionCheckProbesWithoutPreemptingActiveSession() async throws {
        let hostKey = NoisePrivateKey()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true)
        )
        let receivedPings = Mutex<[UInt64]>([])
        await installPingEchoHandler(on: server) { ts in
            receivedPings.withLock { $0.append(ts) }
        }
        let port = try await server.listen()
        defer { Task { await server.stop() } }

        let clientKey = NoisePrivateKey()
        let activeClient = ClientQuicTransport(clientStaticKey: clientKey)
        let ticket = await server.beginPairing(mode: .qrCode)
        _ = try await activeClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        let activeSessionIDBeforeProbe = await server.activeSessionID
        let dualWSSServer = await HostDualWebSocketServer(arbiter: server.arbiter)
        let wssPort = try await dualWSSServer.listen(port: 0)
        defer { Task { await dualWSSServer.stop() } }

        let engine = makeLoopbackConnectionCheckEngine(clientKey: clientKey, tailnetPort: port, dualWSSPort: wssPort)
        let routes: [TransportRoute] = try [
            .localNetwork(host: "127.0.0.1", port: port),
            .tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")),
            .cloudflareNamedTunnel(hostname: "mac.example.com")
        ]

        let diagnose: @Sendable (HostAllowance) async -> [RouteDiagnosticResult] = { allowance in
            await engine.diagnoseRoutes(
                routes,
                hostPublicKey: hostKey.publicKey,
                hostAllowance: allowance,
                timeoutSeconds: 2.0
            )
        }
        await assertFreeExtraHostConnectionCheck(diagnose(.free(.extra)))
        await assertFreeIncludedHostConnectionCheck(diagnose(.free(.included)))
        await assertPersonalConnectionCheck(diagnose(.personal))

        #expect(await server.activeSessionID == activeSessionIDBeforeProbe)
        let pingFrame = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 777).encode())
        try await activeClient.sendFrame(pingFrame)
        let pongFrame = try await activeClient.receiveFrame()
        #expect(try ControlMessage.decode(pongFrame.payload) == .pong(timestampMs: 777))
        #expect(receivedPings.withLock { $0 } == [777])
        await activeClient.close()
    }

    @Test("Tightening TailscalePeerPolicy disconnects an active unauthorized Tailscale session")
    func tighteningTailscalePolicyDisconnectsActiveTailscaleSession() async throws {
        let hostKey = NoisePrivateKey()
        let fakeVerifier = StubTailnetPeerVerifier(
            whoisByAddress: [
                "100.80.12.10": .success(
                    TailscalePeerIdentity(nodeID: "n-1", loginName: "guest@example.com", isOnline: true)
                )
            ]
        )
        let relay = makeTailnetRelayHost(
            hostKey: hostKey,
            peerStore: InMemoryPeerStore(),
            verifier: fakeVerifier,
            policy: .anyOnlineTailnetPeer,
            peerAddress: "100.80.12.10"
        )
        let server = relay.server
        let port = try await server.listen()
        defer { Task { await relay.stop() } }

        let client = ClientQuicTransport()
        let ticket = await server.beginPairing(mode: .qrCode)
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "Guest Phone"
        )
        #expect(await server.activeSessionID != nil)

        await server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        #expect(await server.activeSessionID == nil)
        await client.close()
    }

    @Test("HostQuicServer fails closed when Tailscale LocalAPI is unconfigured or stopped mid-whois")
    func hostQuicServerFailsClosedWithoutLocalAPIOrMidWhoisStop() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let unconfigured = makeTailnetRelayHost(
            hostKey: hostKey,
            peerStore: peerStore,
            verifier: nil,
            peerAddress: "100.80.12.50"
        )
        let unconfiguredPort = try await unconfigured.server.listen()
        defer { Task { await unconfigured.stop() } }
        let ticket = await unconfigured.server.beginPairing(mode: .qrCode)
        let unavailable = NetworkAdapterError.tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI is unavailable")
        try await expectRejectedTailscalePairing(unconfiguredPort, hostKey.publicKey, ticket.preSharedKey, unavailable)
        #expect(try await peerStore.loadPeers().isEmpty)

        let gatedVerifier = GatedWhoisPeerVerifier()
        let gated = makeTailnetRelayHost(
            hostKey: hostKey,
            peerStore: peerStore,
            verifier: gatedVerifier,
            peerAddress: "100.80.12.51"
        )
        let gatedPort = try await gated.server.listen()
        let gatedTicket = await gated.server.beginPairing(mode: .qrCode)
        let client = ClientQuicTransport()
        let pairTask = Task {
            defer { gatedVerifier.abortWait() }
            return try await client.pair(
                host: "127.0.0.1",
                port: gatedPort,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: gatedTicket.preSharedKey,
                clientName: "Stop Race Phone"
            )
        }
        #expect(await gatedVerifier.waitUntilWhoisEntered())
        await gated.stop()
        gatedVerifier.releaseWhois()
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await pairTask.value
        }
        #expect(try await peerStore.loadPeers().isEmpty)
        await client.close()
    }

    @Test("ConnectionCheckEngine maps stalled probes to bounded timeout unreachable status")
    func connectionCheckMapsStalledProbeToTimeout() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let engine = ConnectionCheckEngine(
            tailnetDialEndpoint: { _ in QuicDialEndpoint(host: "100.80.12.5", port: 7443) },
            probeQUIC: { _, _, _, timeoutSeconds throws(NetworkAdapterError) in
                try await runWithTimeout(seconds: timeoutSeconds) {
                    try await Task.sleep(for: .seconds(5))
                    return 0
                }
            }
        )
        let result = try await engine.diagnoseRoute(
            .tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")),
            hostPublicKey: hostKey,
            hostAllowance: .personal,
            timeoutSeconds: 0.1
        )
        #expect(result.status == .unreachable(.timedOut))
    }

    @Test("ConnectionCheckEngine reports LocalAPI unavailability as unreachable instead of policy authFailed")
    func connectionCheckPreservesLocalAPIUnavailableAsUnreachable() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let clientKey = NoisePrivateKey()
        try await peerStore.savePeer(
            PairedPeer(
                id: clientKey.publicKey.hexString,
                name: "Alex iPhone",
                publicKey: clientKey.publicKey,
                pairedAtUnixSeconds: 100
            )
        )
        let relay = makeTailnetRelayHost(
            hostKey: hostKey,
            peerStore: peerStore,
            verifier: nil,
            peerAddress: "100.80.12.77"
        )
        let port = try await relay.server.listen()
        defer { Task { await relay.stop() } }

        let engine = ConnectionCheckEngine(
            clientStaticKey: clientKey,
            tailnetDialEndpoint: { _ in QuicDialEndpoint(host: "127.0.0.1", port: port) }
        )
        let result = try await engine.diagnoseRoute(
            .tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")),
            hostPublicKey: hostKey.publicKey,
            hostAllowance: .personal,
            timeoutSeconds: 2.0
        )
        if case .unreachable = result.status {
        } else {
            Issue.record("Expected unreachable for LocalAPI unavailability, got \(result.status)")
        }
    }

    @Test("Tightening TailscalePeerPolicy during manual SAS wait rejects activation before session install")
    func tighteningPolicyDuringManualSASWaitRejectsActivation() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let fakeVerifier = StubTailnetPeerVerifier(
            whoisByAddress: [
                "100.80.12.10": .success(
                    TailscalePeerIdentity(nodeID: "n-1", loginName: "guest@example.com", isOnline: true)
                )
            ]
        )
        let approvalGate = ManualApprovalGate()
        let relay = makeTailnetRelayHost(
            hostKey: hostKey,
            peerStore: peerStore,
            verifier: fakeVerifier,
            policy: .anyOnlineTailnetPeer,
            peerAddress: "100.80.12.10"
        )
        let server = relay.server
        await server.setManualSASVerifier { _ in await approvalGate.waitForDecision() }
        let port = try await server.listen()
        defer { Task { await relay.stop() } }

        let ticket = await server.beginPairing(mode: .manualDetails)
        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        let pairTask = Task {
            defer { approvalGate.abortWait() }
            return try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                clientName: "Guest Phone"
            )
        }
        #expect(await approvalGate.waitUntilEntered())
        await server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        approvalGate.resolve(approved: true)

        await #expect(throws: NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")) {
            _ = try await pairTask.value
        }
        #expect(await server.activeSessionID == nil)
        #expect(try await peerStore.loadPeers().isEmpty)
    }
}

@Suite("TransportIntegration Test Gate Bounds", .timeLimit(.minutes(1)))
struct TransportIntegrationTestGateBoundsTests {
    @Test("GatedWhoisPeerVerifier returns false on abort, cancellation, and timeout")
    func gatedWhoisReturnsFalseOnAbortCancellationAndTimeout() async throws {
        let preAborted = GatedWhoisPeerVerifier()
        preAborted.abortWait()
        #expect(await preAborted.waitUntilWhoisEntered(timeout: .seconds(5)) == false)

        let aborted = GatedWhoisPeerVerifier()
        let abortedTask = Task { await aborted.waitUntilWhoisEntered(timeout: .seconds(5)) }
        try await waitForNetworkTestCondition(label: "whois-abort-waiter") { aborted.enteredWaiterCount == 1 }
        aborted.abortWait()
        #expect(await abortedTask.value == false)

        let cancelled = GatedWhoisPeerVerifier()
        let cancelledTask = Task { await cancelled.waitUntilWhoisEntered(timeout: .seconds(5)) }
        try await waitForNetworkTestCondition(label: "whois-cancel-waiter") { cancelled.enteredWaiterCount == 1 }
        cancelledTask.cancel()
        #expect(await cancelledTask.value == false)

        let timedOut = GatedWhoisPeerVerifier()
        #expect(await timedOut.waitUntilWhoisEntered(timeout: .milliseconds(20)) == false)
    }

    @Test("ManualApprovalGate returns false on abort, cancellation, and timeout")
    func manualApprovalGateReturnsFalseOnAbortCancellationAndTimeout() async throws {
        let preAborted = ManualApprovalGate()
        preAborted.abortWait()
        #expect(await preAborted.waitUntilEntered(timeout: .seconds(5)) == false)

        let aborted = ManualApprovalGate()
        let abortedTask = Task { await aborted.waitUntilEntered(timeout: .seconds(5)) }
        try await waitForNetworkTestCondition(label: "approval-abort-waiter") { aborted.enteredWaiterCount == 1 }
        aborted.abortWait()
        #expect(await abortedTask.value == false)

        let cancelled = ManualApprovalGate()
        let cancelledTask = Task { await cancelled.waitUntilEntered(timeout: .seconds(5)) }
        try await waitForNetworkTestCondition(label: "approval-cancel-waiter") { cancelled.enteredWaiterCount == 1 }
        cancelledTask.cancel()
        #expect(await cancelledTask.value == false)

        let cancelledDecision = ManualApprovalGate()
        let decisionTask = Task { await cancelledDecision.waitForDecision() }
        try await waitForNetworkTestCondition(label: "approval-decision-waiter") {
            cancelledDecision.decisionWaiterCount == 1
        }
        decisionTask.cancel()
        #expect(await decisionTask.value == false)

        let timedOut = ManualApprovalGate()
        #expect(await timedOut.waitUntilEntered(timeout: .milliseconds(20)) == false)
    }
}
