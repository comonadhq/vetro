import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Testing
@testable import NetworkAdapters

actor GatedPeerStore: PeerStore {
    enum GateOperation {
        case loadPeers
        case containsPeer
        case savePeer
    }

    private var peersByKeyHex: [String: PairedPeer] = [:]
    private var armedGate: GateOperation?
    private var hasEnteredGate = false
    private var enterWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private var hasReleasedGate = false

    init(initialPeers: [PairedPeer] = []) {
        for peer in initialPeers {
            peersByKeyHex[peer.publicKeyHex] = peer
        }
    }

    func armGate(on operation: GateOperation) {
        armedGate = operation
        hasEnteredGate = false
        hasReleasedGate = false
    }

    func waitUntilGateEntered() async {
        if hasEnteredGate {
            return
        }
        await withCheckedContinuation { continuation in
            enterWaiter = continuation
        }
    }

    func releaseGate() {
        hasReleasedGate = true
        if let waiter = releaseWaiter {
            releaseWaiter = nil
            waiter.resume()
        }
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        let snapshot = peersByKeyHex.values.sorted { $0.pairedAtUnixSeconds < $1.pairedAtUnixSeconds }
        await pauseIfArmed(.loadPeers)
        return snapshot
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        await pauseIfArmed(.savePeer)
        peersByKeyHex[peer.publicKeyHex] = peer
    }

    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        peersByKeyHex.removeValue(forKey: publicKey.hexString)
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        let matched = peersByKeyHex[publicKey.hexString] != nil
        await pauseIfArmed(.containsPeer)
        return matched
    }

    private func pauseIfArmed(_ operation: GateOperation) async {
        guard armedGate == operation else {
            return
        }
        armedGate = nil
        hasEnteredGate = true
        if let waiter = enterWaiter {
            enterWaiter = nil
            waiter.resume()
        }
        guard !hasReleasedGate else {
            return
        }
        await withCheckedContinuation { continuation in
            releaseWaiter = continuation
        }
    }
}

@Suite("QUIC Revocation and Lifecycle Concurrency Regression Suite")
struct QuicLifecycleConcurrencyTests {
    @Test("Revocation during suspended reconnect loadPeers rejects the stale allowlist result")
    func revocationDuringSuspendedReconnectLoadPeersRejectsSession() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = GatedPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        await peerStore.armGate(on: .loadPeers)

        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)

        let reconnectTask = Task {
            try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }

        await peerStore.waitUntilGateEntered()
        try await server.revokePeer(publicKey: clientKey.publicKey)
        await peerStore.releaseGate()

        let outcome = await reconnectTask.result
        if case .success = outcome {
            Issue.record("Stale loadPeers allowlist must not authorize a revoked peer")
        }
        #expect(await server.activePeerPublicKey == nil)
        #expect(try await peerStore.loadPeers().isEmpty)

        await client.close()
        await server.stop()
    }

    @Test("Revocation during suspended pairing containsPeer does not re-save the revoked peer")
    func revocationDuringSuspendedPairingContainsPeerDoesNotResavePeer() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = GatedPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        await peerStore.armGate(on: .containsPeer)

        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .qrCode)
        let client = ClientQuicTransport(clientStaticKey: clientKey)

        let pairTask = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                clientName: "iPhone"
            )
        }

        await peerStore.waitUntilGateEntered()
        try await server.revokePeer(publicKey: clientKey.publicKey)
        await peerStore.releaseGate()

        let outcome = await pairTask.result
        if case .success = outcome {
            Issue.record("Pairing must fail when the peer is revoked while containsPeer is suspended")
        }
        #expect(await server.activePeerPublicKey == nil)
        #expect(try await peerStore.loadPeers().isEmpty)

        await client.close()
        await server.stop()
    }

    @Test("Revocation during suspended pairing savePeer rolls back an existing peer")
    func revocationDuringSuspendedPairingSavePeerRollsBackExistingPeer() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = GatedPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        await peerStore.armGate(on: .savePeer)

        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .qrCode)
        let client = ClientQuicTransport(clientStaticKey: clientKey)

        let pairTask = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                clientName: "iPhone"
            )
        }

        await peerStore.waitUntilGateEntered()
        try await server.revokePeer(publicKey: clientKey.publicKey)
        await peerStore.releaseGate()

        let outcome = await pairTask.result
        if case .success = outcome {
            Issue.record("Pairing must fail when the peer is revoked while savePeer is suspended")
        }
        #expect(await server.activePeerPublicKey == nil)
        #expect(try await peerStore.loadPeers().isEmpty)

        await client.close()
        await server.stop()
    }
}
