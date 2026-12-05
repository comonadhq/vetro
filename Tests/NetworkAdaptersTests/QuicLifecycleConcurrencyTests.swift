import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Testing
import TransportCore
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
        let deadline = ContinuousClock.now + .seconds(10)
        while !hasEnteredGate, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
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

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        peersByKeyHex[publicKey.hexString]?.tailnetNodeID = nodeID
    }

    func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        peersByKeyHex = peersByKeyHex.mapValues(\.withoutTailnetNodeID)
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
        guard !hasReleasedGate else {
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if hasReleasedGate || Task.isCancelled {
                    continuation.resume()
                } else {
                    releaseWaiter = continuation
                }
            }
        } onCancel: {
            Task { await self.releaseGate() }
        }
    }
}

@Suite("QUIC Revocation and Lifecycle Concurrency Regression Suite", .timeLimit(.minutes(1)))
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

    @Test("Suspended earlier pairing save cannot restore a peer revoked after a second pairing saved")
    func suspendedEarlierPairingSaveCannotRestorePeerRevokedAfterSecondPairing() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = GatedPeerStore()
        await peerStore.armGate(on: .savePeer)

        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        let firstTicket = await server.beginPairing(mode: .qrCode)
        let firstClient = ClientQuicTransport(clientStaticKey: clientKey)

        let firstPairTask = Task {
            try await firstClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: firstTicket.preSharedKey,
                clientName: "iPhone First"
            )
        }

        await peerStore.waitUntilGateEntered()

        let secondTicket = await server.beginPairing(mode: .qrCode)
        let secondClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await secondClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: secondTicket.preSharedKey,
            clientName: "iPhone Second"
        )
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        try await server.revokePeer(publicKey: clientKey.publicKey)
        #expect(try await peerStore.loadPeers().isEmpty)

        await peerStore.releaseGate()

        let firstOutcome = await firstPairTask.result
        if case .success = firstOutcome {
            Issue.record("Earlier suspended pairing must fail after peer revocation")
        }
        #expect(await server.activePeerPublicKey == nil)
        #expect(try await peerStore.loadPeers().isEmpty)

        let reconnectClient = ClientQuicTransport(clientStaticKey: clientKey)
        let reconnectOutcome: Result<String, any Error>
        do {
            reconnectOutcome = try await .success(
                reconnectClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
            )
        } catch {
            reconnectOutcome = .failure(error)
        }
        if case .success = reconnectOutcome {
            Issue.record("Revoked peer must not reconnect after stale suspended pairing save resumes")
        }

        await reconnectClient.close()
        await secondClient.close()
        await firstClient.close()
        await server.stop()
    }

    @Test("Earlier suspended pairing failing ready ack does not delete a second successful pairing record")
    func earlierSuspendedPairingFailureDoesNotDeleteSecondSuccessfulPairing() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = GatedPeerStore()
        await peerStore.armGate(on: .savePeer)

        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        let firstTicket = await server.beginPairing(mode: .qrCode)
        let firstChannel = try await openConfirmedPairingChannel(
            port: port,
            hostPublicKey: hostKey.publicKey,
            clientKey: clientKey,
            ticket: firstTicket,
            clientName: "iPhone First"
        )

        await peerStore.waitUntilGateEntered()

        let secondTicket = await server.beginPairing(mode: .qrCode)
        let secondClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await secondClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: secondTicket.preSharedKey,
            clientName: "iPhone Second"
        )
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        await firstChannel.close()
        try await Task.sleep(for: .milliseconds(50))
        await peerStore.releaseGate()
        try await Task.sleep(for: .milliseconds(50))

        #expect(try await peerStore.loadPeers().count == 1)

        await secondClient.close()
        let reconnectClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await reconnectClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        await reconnectClient.close()
        await server.stop()
    }

    private func openConfirmedPairingChannel(
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        clientKey: NoisePrivateKey,
        ticket: PairingTicket,
        clientName: String
    ) async throws -> QuicStreamChannel {
        var initiator = try HandshakeState(
            pattern: .ikPSK2,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostPublicKey,
            prologue: HostQuicConfiguration.protocolPrologue,
            preSharedKey: ticket.preSharedKey
        )
        let msg1 = try initiator.writeMessage(payload: Data(clientName.utf8))
        let wire = try HandshakeClientMessage.pairing(ticketID: ticket.ticketID, noiseMessage1: msg1).encode()
        let queue = DispatchQueue(label: "test.pairing.overlap.rollback")
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let connection = NWConnection(
            to: .hostPort(host: "127.0.0.1", port: nwPort),
            using: makeClientQuicParameters(queue: queue)
        )
        try await waitUntilConnectionReady(connection, queue: queue)
        let channel = QuicStreamChannel(connection: connection)
        try await channel.sendRaw(wire)
        let response = try await HandshakeServerResponse.read(from: channel)
        guard case let .accepted(msg2) = response else {
            await channel.close()
            throw NetworkAdapterError.invalidHandshakeHeader
        }
        _ = try initiator.readMessage(msg2)
        var session = try initiator.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        let confirm = try session.encrypt(HandshakeConfirmation.clientTag)
        try await channel.sendLengthPrefixedCiphertext(confirm)
        return channel
    }
}

extension QuicLifecycleConcurrencyTests {
    @Test("Connection waiting for first handshake message cannot survive stop and register after restart")
    func preHandshakeConnectionCannotSurviveStopAndRegisterAfterRestart() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let firstPort = try await server.listen(port: 0)

        let queue = DispatchQueue(label: "test.prehandshake.stop")
        let nwPort = try #require(NWEndpoint.Port(rawValue: firstPort))
        let connection = NWConnection(
            to: .hostPort(host: "127.0.0.1", port: nwPort),
            using: makeClientQuicParameters(queue: queue)
        )
        try await waitUntilConnectionReady(connection, queue: queue)
        let staleChannel = QuicStreamChannel(connection: connection)
        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let msg1 = try initiator.writeMessage()
        let wire = try HandshakeClientMessage.reconnect(noiseMessage1: msg1).encode()
        let wirePrefix = Data(wire.prefix(3))
        let wireSuffix = Data(wire.dropFirst(3))

        try await staleChannel.sendRaw(wirePrefix)
        let acceptDeadline = ContinuousClock.now + .seconds(2)
        while await server.acceptedChannels.isEmpty, ContinuousClock.now < acceptDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await server.acceptedChannels.count == 1)

        await server.stop()
        #expect(await server.acceptedChannels.isEmpty)
        let restartedPort = try await server.listen(port: 0)

        let response: HandshakeServerResponse? = await withBoundedChannelCheck {
            try? await staleChannel.sendRaw(wireSuffix)
            return try? await HandshakeServerResponse.read(from: staleChannel)
        }
        if case .accepted = response {
            Issue.record("Pre-stop connection must be closed on stop and never accepted after restart")
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await server.activePeerPublicKey == nil)

        await staleChannel.close()

        let freshClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await freshClient.connect(host: "127.0.0.1", port: restartedPort, hostPublicKey: hostKey.publicKey)
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        await freshClient.close()
        await server.stop()
    }

    @Test("Failed replacement listen preserves existing listener and accepts clients on original port")
    func failedRelistenPreservesExistingListenerAndAcceptsClients() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(hostName: "Vetro Studio", enableBonjour: true)
        )
        let originalPort = try await server.listen(port: 0)

        let blockingServer = HostQuicServer(hostStaticKey: NoisePrivateKey(), peerStore: InMemoryPeerStore())
        let occupiedPort = try await blockingServer.listen(port: 0)

        let relistenFailed: Bool
        do {
            _ = try await server.listen(port: occupiedPort)
            relistenFailed = false
        } catch {
            relistenFailed = true
        }
        #expect(relistenFailed)
        try #require(await server.boundPort == originalPort)

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: originalPort, hostPublicKey: hostKey.publicKey)
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        await client.close()
        await blockingServer.stop()
        await server.stop()
    }

    private func withBoundedChannelCheck<T: Sendable>(
        timeout: Duration = .milliseconds(300),
        _ operation: @escaping @Sendable () async -> T?
    ) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask {
                await operation()
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next().flatMap(\.self)
            group.cancelAll()
            return first
        }
    }
}
