import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Host Tailscale Displaced Session Policy Rollback", .timeLimit(.minutes(1)))
struct HostTailscalePolicyRollbackTests {
    @Test("Policy denial during same-key LAN reconnect ready send prevents rollback of displaced Tailscale session")
    func policyDenialDuringDisplacedLANReconnectPreventsRestoringTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "alice@example.com")
        defer { Task { await fixture.tearDown() } }

        let lanReconnect = Task {
            try await fixture.lanClient.connect(
                host: "127.0.0.1",
                port: fixture.port,
                hostPublicKey: fixture.hostKey.publicKey
            )
        }
        let entered = await fixture.readyGate.waitUntilEntered()
        #expect(entered)
        #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

        await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        await fixture.readyGate.release()

        let outcome = await lanReconnect.result
        if case .success = outcome {
            Issue.record("Expected gated LAN reconnect ready send to fail")
        }
        #expect(await fixture.server.activeSessionID == nil)
        #expect(await fixture.server.activePeerPublicKey == nil)
    }

    @Test("Offline whois during same-key LAN reconnect ready send prevents rollback of displaced Tailscale session")
    func offlineWhoisDuringDisplacedLANReconnectPreventsRestoringTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        defer { Task { await fixture.tearDown() } }

        let lanReconnect = Task {
            try await fixture.lanClient.connect(
                host: "127.0.0.1",
                port: fixture.port,
                hostPublicKey: fixture.hostKey.publicKey
            )
        }
        let entered = await fixture.readyGate.waitUntilEntered()
        #expect(entered)
        #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

        await fixture.localAPI.setIdentity(
            for: "100.80.12.10",
            identity: TailscalePeerIdentity(nodeID: "node-1", loginName: "owner@example.com", isOnline: false)
        )
        await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        await fixture.readyGate.release()

        let outcome = await lanReconnect.result
        if case .success = outcome {
            Issue.record("Expected gated LAN reconnect ready send to fail")
        }
        #expect(await fixture.server.activeSessionID == nil)
        #expect(await fixture.server.activePeerPublicKey == nil)
    }

    @Test("Valid policy recheck during same-key LAN reconnect ready send still restores Tailscale session on rollback")
    func allowedPolicyRecheckDuringDisplacedLANReconnectRestoresTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        defer { Task { await fixture.tearDown() } }

        let lanReconnect = Task {
            try await fixture.lanClient.connect(
                host: "127.0.0.1",
                port: fixture.port,
                hostPublicKey: fixture.hostKey.publicKey
            )
        }
        let entered = await fixture.readyGate.waitUntilEntered()
        #expect(entered)
        #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

        await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        await fixture.readyGate.release()

        let outcome = await lanReconnect.result
        if case .success = outcome {
            Issue.record("Expected gated LAN reconnect ready send to fail")
        }
        #expect(await fixture.server.activeSessionID == fixture.initialSessionID)
        #expect(await fixture.server.activeConnection?.transportKind == .tailscaleDirect)
        #expect(await fixture.server.activePeerPublicKey == fixture.clientKey.publicKey)
    }

    @Test("Overlapping older policy update does not evict a displaced Tailscale session refreshed by a newer update")
    func overlappingPolicyUpdateDoesNotEvictFreshlyAuthorizedDisplacedTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(
            loginName: "alice@example.com",
            secondRemoteAddress: "100.80.12.11",
            extraIdentities: [
                "100.80.12.11": TailscalePeerIdentity(nodeID: "node-2", loginName: "bob@example.com", isOnline: true)
            ]
        )
        let whoisGate = ReadyDeliveryGate()
        defer {
            Task {
                await whoisGate.release()
                await fixture.tearDown()
            }
        }

        let secondReconnect = Task {
            try await fixture.lanClient.connect(
                host: "127.0.0.1",
                port: fixture.port,
                hostPublicKey: fixture.hostKey.publicKey
            )
        }
        #expect(await fixture.readyGate.waitUntilEntered())

        await fixture.localAPI.armGate(for: "100.80.12.11", gate: whoisGate)
        let olderPolicyUpdate = Task {
            await fixture.server.setTailscalePeerPolicy(.allowedLogins(["alice@example.com", "bob@example.com"]))
        }
        #expect(await whoisGate.waitUntilEntered())

        await fixture.localAPI.setIdentity(
            for: "100.80.12.10",
            identity: TailscalePeerIdentity(nodeID: "node-1", loginName: "bob@example.com", isOnline: true)
        )
        await fixture.server.setTailscalePeerPolicy(.allowedLogins(["alice@example.com", "bob@example.com"]))
        await fixture.server.setTailscalePeerPolicy(.allowedLogins(["bob@example.com"]))

        await whoisGate.release()
        await olderPolicyUpdate.value

        await fixture.readyGate.release()
        let outcome = await secondReconnect.result
        if case .success = outcome {
            Issue.record("Expected gated reconnect ready send to fail")
        }
        #expect(await fixture.server.activeSessionID == fixture.initialSessionID)
        #expect(await fixture.server.activeConnection?.transportKind == .tailscaleDirect)
    }

    @Test("Removing LocalAPI disconnects active Tailscale sessions and prevents displaced rollback")
    func removingLocalAPIDisconnectsActiveAndDisplacedTailscaleSessions() async throws {
        let activeFixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        defer { Task { await activeFixture.tearDown() } }
        await activeFixture.server.setTailscaleLocalAPIClient(nil)
        #expect(await activeFixture.server.activeSessionID == nil)
        #expect(await activeFixture.server.activePeerPublicKey == nil)

        let displacedFixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        defer { Task { await displacedFixture.tearDown() } }
        let lanReconnect = Task {
            try await displacedFixture.lanClient.connect(
                host: "127.0.0.1",
                port: displacedFixture.port,
                hostPublicKey: displacedFixture.hostKey.publicKey
            )
        }
        #expect(await displacedFixture.readyGate.waitUntilEntered())
        await displacedFixture.server.setTailscaleLocalAPIClient(nil)
        await displacedFixture.readyGate.release()
        _ = await lanReconnect.result
        #expect(await displacedFixture.server.activeSessionID == nil)
        #expect(await displacedFixture.server.activePeerPublicKey == nil)
    }

    @Test("Removing LocalAPI cancels an in-flight policy revalidation whois lookup")
    func localAPIRemovalCancelsInFlightPolicyRevalidationWhoisTask() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        let whoisGate = ReadyDeliveryGate()
        defer {
            Task {
                await whoisGate.release()
                await fixture.tearDown()
            }
        }
        await fixture.localAPI.armGate(for: "100.80.12.10", gate: whoisGate)
        let revalidation = Task {
            await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
        }
        #expect(await whoisGate.waitUntilEntered())

        await fixture.server.setTailscaleLocalAPIClient(nil)
        #expect(await whoisGate.waitUntilCancelled())
        await revalidation.value
        #expect(await fixture.server.activeSessionID == nil)
    }

    @Test("Removing and replacing LocalAPI while reconnect awaits loadPeers rejects the stale whois identity")
    func localAPIRemovedAndReplacedDuringHandshakeSuspensionRejectsStaleIdentity() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = GatedPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        await peerStore.armGate(on: .loadPeers)
        let firstLocalAPI = MutableWhoisLocalAPIClient(identities: [
            "100.80.12.10": TailscalePeerIdentity(nodeID: "node-1", loginName: "owner@example.com", isOnline: true)
        ])
        let secondLocalAPI = MutableWhoisLocalAPIClient(identities: [:])
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            tailscaleLocalAPIClient: firstLocalAPI,
            tailscalePeerPolicy: .allowedLogins(["owner@example.com"]),
            remoteAddressExtractor: { _ in "100.80.12.10" }
        )
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        defer {
            Task {
                await peerStore.releaseGate()
                await client.close()
                await server.stop()
            }
        }

        let reconnect = Task {
            try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }
        await peerStore.waitUntilGateEntered()
        await server.setTailscaleLocalAPIClient(nil)
        await server.setTailscaleLocalAPIClient(secondLocalAPI)
        await peerStore.releaseGate()

        let outcome = await reconnect.result
        if case .success = outcome {
            Issue.record("Expected reconnect with stale LocalAPI identity to be rejected")
        }
        #expect(await server.activeSessionID == nil)
    }

    @Test("Replacing LocalAPI immediately evicts active Tailscale sessions and blocks frame exchange")
    func replacingLocalAPIClientImmediatelyEvictsActiveTailscaleSessionBeforeFrameExchange() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        let replacementLocalAPI = MutableWhoisLocalAPIClient(identities: [:])
        defer { Task { await fixture.tearDown() } }

        await fixture.server.setTailscaleLocalAPIClient(replacementLocalAPI)
        #expect(await replacementLocalAPI.whoisCallCount == 0)
        #expect(await fixture.server.activeSessionID == nil)
        #expect(await fixture.server.activePeerPublicKey == nil)

        let payload = try ControlMessage.ping(timestampMs: 42).encode()
        let frame = try WireFrame(channel: .control, payload: payload)
        await #expect(throws: NetworkAdapterError.connectionClosed) {
            try await fixture.server.sendFrame(frame, forSession: fixture.initialSessionID)
        }
    }

    private func makeDisplacedTailscaleFixture(
        loginName: String,
        secondRemoteAddress: String = "192.168.1.50",
        extraIdentities: [String: TailscalePeerIdentity] = [:]
    ) async throws -> DisplacedTailscaleFixture {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        var identities = extraIdentities
        identities["100.80.12.10"] = TailscalePeerIdentity(nodeID: "node-1", loginName: loginName, isOnline: true)
        let localAPI = MutableWhoisLocalAPIClient(identities: identities)
        let simulatedRemote = Mutex<String>("100.80.12.10")
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            tailscaleLocalAPIClient: localAPI,
            tailscalePeerPolicy: .anyOnlineTailnetPeer,
            remoteAddressExtractor: { _ in simulatedRemote.withLock { $0 } }
        )
        let port = try await server.listen(port: 0)
        let tailscaleClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await tailscaleClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let initialSessionID = try #require(await server.activeSessionID)
        try #require(await server.activeConnection?.transportKind == .tailscaleDirect)

        simulatedRemote.withLock { $0 = secondRemoteAddress }
        let readyGate = ReadyDeliveryGate()
        await server.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            await readyGate.enterAndWait()
            throw .connectionClosed
        }
        return DisplacedTailscaleFixture(
            hostKey: hostKey,
            clientKey: clientKey,
            server: server,
            localAPI: localAPI,
            tailscaleClient: tailscaleClient,
            lanClient: ClientQuicTransport(clientStaticKey: clientKey),
            readyGate: readyGate,
            port: port,
            initialSessionID: initialSessionID
        )
    }
}

private struct DisplacedTailscaleFixture: Sendable {
    let hostKey: NoisePrivateKey
    let clientKey: NoisePrivateKey
    let server: HostQuicServer
    let localAPI: MutableWhoisLocalAPIClient
    let tailscaleClient: ClientQuicTransport
    let lanClient: ClientQuicTransport
    let readyGate: ReadyDeliveryGate
    let port: UInt16
    let initialSessionID: UUID

    func tearDown() async {
        await readyGate.release()
        await lanClient.close()
        await tailscaleClient.close()
        await server.stop()
    }
}

private actor MutableWhoisLocalAPIClient: TailscaleLocalAPIClient {
    private var identities: [String: TailscalePeerIdentity]
    private var gatedAddress: String?
    private var gate: ReadyDeliveryGate?
    private(set) var whoisCallCount = 0

    init(identities: [String: TailscalePeerIdentity]) {
        self.identities = identities
    }

    func setIdentity(for address: String, identity: TailscalePeerIdentity) {
        identities[address] = identity
    }

    func armGate(for address: String, gate: ReadyDeliveryGate) {
        gatedAddress = address
        self.gate = gate
    }

    func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus {
        TailscaleSelfStatus(backendState: "Running", tailscaleIPs: ["100.80.12.5"], isOnline: true)
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        whoisCallCount += 1
        if gatedAddress == remoteAddress, let armedGate = gate {
            gatedAddress = nil
            gate = nil
            await armedGate.enterAndWait()
            if Task.isCancelled {
                throw .connectionClosed
            }
        }
        guard let identity = identities[remoteAddress] else {
            throw .tailscalePeerDenied("unknown peer \(remoteAddress)")
        }
        return identity
    }
}

private actor ReadyDeliveryGate {
    private var entered = false
    private var cancelled = false
    private var released = false
    private var enteredWaiter: CheckedContinuation<Bool, Never>?
    private var cancelledWaiter: CheckedContinuation<Bool, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        entered = true
        enteredWaiter?.resume(returning: true)
        enteredWaiter = nil
        guard !released, !Task.isCancelled else {
            if Task.isCancelled {
                markCancelled()
            }
            return
        }
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            await self?.release()
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if released || cancelled || Task.isCancelled {
                    if Task.isCancelled {
                        markCancelled()
                    }
                    continuation.resume()
                } else {
                    releaseWaiter = continuation
                }
            }
        } onCancel: {
            Task { await self.markCancelled() }
        }
        timer.cancel()
    }

    func waitUntilEntered() async -> Bool {
        if entered {
            return true
        }
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            await self?.timeoutEnterWaiter()
        }
        let result = await withCheckedContinuation { continuation in
            if entered {
                continuation.resume(returning: true)
            } else {
                enteredWaiter = continuation
            }
        }
        timer.cancel()
        return result
    }

    func waitUntilCancelled() async -> Bool {
        if cancelled {
            return true
        }
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            await self?.timeoutCancelledWaiter()
        }
        let result = await withCheckedContinuation { continuation in
            if cancelled {
                continuation.resume(returning: true)
            } else {
                cancelledWaiter = continuation
            }
        }
        timer.cancel()
        return result
    }

    func release() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    private func markCancelled() {
        cancelled = true
        cancelledWaiter?.resume(returning: true)
        cancelledWaiter = nil
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    private func timeoutEnterWaiter() {
        enteredWaiter?.resume(returning: false)
        enteredWaiter = nil
    }

    private func timeoutCancelledWaiter() {
        cancelledWaiter?.resume(returning: false)
        cancelledWaiter = nil
    }
}
