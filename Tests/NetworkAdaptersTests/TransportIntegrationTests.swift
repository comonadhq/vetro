import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("TransportIntegration Tailscale Whois Gate and Connection Check")
struct TransportIntegrationTests {
    @Test(
        "HostQuicServer enforces Tailscale whois policy before Noise auth and skips LAN [control:ts-whois-policy-gate]"
    )
    func hostQuicServerEnforcesTailscaleWhoisBeforeNoiseHandshake() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let fakeLocalAPI = StubTailscaleLocalAPIClient(
            whoisByAddress: [
                "100.80.12.99": .success(
                    TailscalePeerIdentity(nodeID: "n-denied", loginName: "intruder@example.com", isOnline: true)
                ),
                "100.80.12.10": .success(
                    TailscalePeerIdentity(nodeID: "n-ok", loginName: "alex@example.com", isOnline: true)
                )
            ]
        )
        let simulatedRemote = Mutex<String>("::ffff:100.80.12.99")
        let connectedKinds = Mutex<[PeerTransportKind]>([])
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true),
            tailscaleLocalAPIClient: fakeLocalAPI,
            tailscalePeerPolicy: .allowedLogins(["alex@example.com"]),
            remoteAddressExtractor: { _ in simulatedRemote.withLock { $0 } }
        )
        await server.setSessionEventHandler { event in
            if case let .connected(session) = event {
                connectedKinds.withLock { $0.append(session.transportKind) }
            }
        }
        let port = try await server.listen()
        defer { Task { await server.stop() } }

        let ticket = await server.beginPairing(mode: .qrCode)
        try await expectTailscaleDeniedPairing(port: port, hostKey: hostKey.publicKey, psk: ticket.preSharedKey)
        #expect(try await peerStore.loadPeers().isEmpty)
        #expect(await fakeLocalAPI.whoisCallCount == 1)

        simulatedRemote.withLock { $0 = "100.80.12.10" }
        let authorizedClient = ClientQuicTransport()
        _ = try await authorizedClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        #expect(try await peerStore.loadPeers().count == 1)
        try await waitForNetworkTestCondition(label: "tailscale") { connectedKinds.withLock { $0.count >= 1 } }
        #expect(connectedKinds.withLock { $0.last } == .tailscaleDirect)
        await authorizedClient.close()

        simulatedRemote.withLock { $0 = "192.168.1.25" }
        let whoisBeforeLAN = await fakeLocalAPI.whoisCallCount
        _ = try await authorizedClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        #expect(await fakeLocalAPI.whoisCallCount == whoisBeforeLAN)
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
        let dualWSSPort = try await dualWSSServer.listen(port: 0)
        defer { Task { await dualWSSServer.stop() } }

        let engine = makeLoopbackConnectionCheckEngine(clientKey: clientKey, dualWSSPort: dualWSSPort)
        let routes: [TransportRoute] = [
            .localNetwork(host: "127.0.0.1", port: port),
            .tailscaleDirect(host: "127.0.0.1", port: port),
            .cloudflareNamedTunnel(hostname: "mac.example.com")
        ]

        let freeResults = await engine.diagnoseRoutes(
            routes,
            hostPublicKey: hostKey.publicKey,
            canUseBYORemote: false,
            timeoutSeconds: 2.0
        )
        assertFreeConnectionCheck(freeResults)

        let personalResults = await engine.diagnoseRoutes(
            routes,
            hostPublicKey: hostKey.publicKey,
            canUseBYORemote: true,
            timeoutSeconds: 2.0
        )
        assertPersonalConnectionCheck(personalResults)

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
        let fakeLocalAPI = StubTailscaleLocalAPIClient(
            whoisByAddress: [
                "100.80.12.10": .success(
                    TailscalePeerIdentity(nodeID: "n-1", loginName: "guest@example.com", isOnline: true)
                )
            ]
        )
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true),
            tailscaleLocalAPIClient: fakeLocalAPI,
            tailscalePeerPolicy: .anyOnlineTailnetPeer,
            remoteAddressExtractor: { _ in "100.80.12.10" }
        )
        let port = try await server.listen()
        defer { Task { await server.stop() } }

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
        let unconfiguredServer = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true),
            tailscaleLocalAPIClient: nil,
            remoteAddressExtractor: { _ in "100.80.12.50" }
        )
        let unconfiguredPort = try await unconfiguredServer.listen()
        defer { Task { await unconfiguredServer.stop() } }
        let ticket = await unconfiguredServer.beginPairing(mode: .qrCode)
        try await expectTailscaleLocalAPIUnavailablePairing(
            port: unconfiguredPort,
            hostKey: hostKey.publicKey,
            psk: ticket.preSharedKey
        )
        #expect(try await peerStore.loadPeers().isEmpty)

        let gatedLocalAPI = GatedWhoisLocalAPIClient()
        let gatedServer = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true),
            tailscaleLocalAPIClient: gatedLocalAPI,
            remoteAddressExtractor: { _ in "100.80.12.51" }
        )
        let gatedPort = try await gatedServer.listen()
        let gatedTicket = await gatedServer.beginPairing(mode: .qrCode)
        let client = ClientQuicTransport()
        let pairTask = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: gatedPort,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: gatedTicket.preSharedKey,
                clientName: "Stop Race Phone"
            )
        }
        await gatedLocalAPI.waitUntilWhoisEntered()
        await gatedServer.stop()
        await gatedLocalAPI.releaseWhois()
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await pairTask.value
        }
        #expect(try await peerStore.loadPeers().isEmpty)
        await client.close()
    }

    @Test("ConnectionCheckEngine maps stalled probes to bounded timeout unreachable status")
    func connectionCheckMapsStalledProbeToTimeout() async {
        let hostKey = NoisePrivateKey().publicKey
        let engine = ConnectionCheckEngine { _, _, _, timeoutSeconds throws(NetworkAdapterError) in
            try await runWithTimeout(seconds: timeoutSeconds) {
                try await Task.sleep(for: .seconds(5))
                return 0
            }
        }
        let result = await engine.diagnoseRoute(
            .tailscaleDirect(host: "100.80.12.5", port: 7443),
            hostPublicKey: hostKey,
            canUseBYORemote: true,
            timeoutSeconds: 0.1
        )
        #expect(result.status == .unreachable(reason: "Connection timed out."))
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
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true),
            tailscaleLocalAPIClient: nil,
            remoteAddressExtractor: { _ in "100.80.12.77" }
        )
        let port = try await server.listen()
        defer { Task { await server.stop() } }

        let engine = ConnectionCheckEngine(clientStaticKey: clientKey)
        let result = await engine.diagnoseRoute(
            .tailscaleDirect(host: "127.0.0.1", port: port),
            hostPublicKey: hostKey.publicKey,
            canUseBYORemote: true,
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
        let fakeLocalAPI = StubTailscaleLocalAPIClient(
            whoisByAddress: [
                "100.80.12.10": .success(
                    TailscalePeerIdentity(nodeID: "n-1", loginName: "guest@example.com", isOnline: true)
                )
            ]
        )
        let approvalGate = ManualApprovalGate()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true),
            manualSASVerifier: { _ in await approvalGate.waitForDecision() },
            tailscaleLocalAPIClient: fakeLocalAPI,
            tailscalePeerPolicy: .anyOnlineTailnetPeer,
            remoteAddressExtractor: { _ in "100.80.12.10" }
        )
        let port = try await server.listen()
        defer { Task { await server.stop() } }

        let ticket = await server.beginPairing(mode: .manualDetails)
        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        let pairTask = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                clientName: "Guest Phone"
            )
        }
        await approvalGate.waitUntilEntered()
        await server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        await approvalGate.resolve(approved: true)

        await #expect(throws: NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")) {
            _ = try await pairTask.value
        }
        #expect(await server.activeSessionID == nil)
        #expect(try await peerStore.loadPeers().isEmpty)
    }
}

private func expectTailscaleDeniedPairing(
    port: UInt16,
    hostKey: NoisePublicKey,
    psk: NoisePreSharedKey
) async throws {
    let deniedClient = ClientQuicTransport()
    defer { Task { await deniedClient.close() } }
    do {
        _ = try await deniedClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey,
            preSharedKey: psk,
            clientName: "Denied Phone"
        )
        Issue.record("Expected unauthorized Tailscale peer to be rejected")
    } catch {
        #expect(error == .tailscalePeerDenied("remote Tailscale peer denied by host policy"))
    }
}

private func expectTailscaleLocalAPIUnavailablePairing(
    port: UInt16,
    hostKey: NoisePublicKey,
    psk: NoisePreSharedKey
) async throws {
    let client = ClientQuicTransport()
    defer { Task { await client.close() } }
    do {
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey,
            preSharedKey: psk,
            clientName: "Unconfigured Phone"
        )
        Issue.record("Expected LocalAPI unavailability rejection")
    } catch {
        #expect(error == .tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI is unavailable"))
    }
}

private func installPingEchoHandler(
    on server: HostQuicServer,
    onPing: @escaping @Sendable (UInt64) -> Void
) async {
    await server.setFrameHandler { sessionID, action, host in
        if case let .acceptControl(.ping(ts)) = action {
            onPing(ts)
            if let payload = try? ControlMessage.pong(timestampMs: ts).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        }
    }
}

private func assertFreeConnectionCheck(_ results: [RouteDiagnosticResult]) {
    #expect(results.count == 3)
    guard case let .reachable(latencyMs) = results[0].status else {
        Issue.record("Expected LAN route reachable, got \(results[0].status)")
        return
    }
    #expect(latencyMs >= 0)
    guard case .tierRestricted = results[1].status else {
        Issue.record("Expected Tailscale route tierRestricted for Free tier, got \(results[1].status)")
        return
    }
    guard case .tierRestricted = results[2].status else {
        Issue.record("Expected Cloudflare route tierRestricted for Free tier, got \(results[2].status)")
        return
    }
}

private func assertPersonalConnectionCheck(_ results: [RouteDiagnosticResult]) {
    guard case .reachable = results[1].status else {
        Issue.record("Expected Tailscale route reachable for Personal tier, got \(results[1].status)")
        return
    }
    guard case .reachable = results[2].status else {
        Issue.record("Expected Cloudflare Dual-WSS route reachable for Personal tier, got \(results[2].status)")
        return
    }
}

private actor StubTailscaleLocalAPIClient: TailscaleLocalAPIClient {
    private let whoisByAddress: [String: Result<TailscalePeerIdentity, NetworkAdapterError>]
    private(set) var whoisCallCount = 0

    init(whoisByAddress: [String: Result<TailscalePeerIdentity, NetworkAdapterError>]) {
        self.whoisByAddress = whoisByAddress
    }

    func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus {
        TailscaleSelfStatus(backendState: "Running", tailscaleIPs: ["100.80.12.5"], isOnline: true)
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        whoisCallCount += 1
        let normalized = TailscaleAddressClassifier.normalizeIPAddress(remoteAddress)
        if let result = whoisByAddress[normalized] {
            return try result.get()
        }
        throw .tailscalePeerDenied("unknown peer \(normalized)")
    }
}

private actor GatedWhoisLocalAPIClient: TailscaleLocalAPIClient {
    private var entered = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private var released = false

    func waitUntilWhoisEntered() async {
        if entered {
            return
        }
        await withCheckedContinuation { continuation in
            enteredWaiter = continuation
        }
    }

    func releaseWhois() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus {
        TailscaleSelfStatus(backendState: "Running", tailscaleIPs: ["100.80.12.5"], isOnline: true)
    }

    func whois(remoteAddress _: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        entered = true
        enteredWaiter?.resume()
        enteredWaiter = nil
        if !released {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    releaseWaiter = continuation
                }
            } onCancel: {
                Task { await self.releaseWhois() }
            }
        }
        return TailscalePeerIdentity(nodeID: "n-gated", loginName: "alex@example.com", isOnline: true)
    }
}

private actor ManualApprovalGate {
    private var entered = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var decisionWaiter: CheckedContinuation<Bool, Never>?

    func waitForDecision() async -> Bool {
        entered = true
        enteredWaiter?.resume()
        enteredWaiter = nil
        return await withCheckedContinuation { decisionWaiter = $0 }
    }

    func waitUntilEntered() async {
        if !entered {
            await withCheckedContinuation { enteredWaiter = $0 }
        }
    }

    func resolve(approved: Bool) {
        decisionWaiter?.resume(returning: approved)
        decisionWaiter = nil
    }
}
