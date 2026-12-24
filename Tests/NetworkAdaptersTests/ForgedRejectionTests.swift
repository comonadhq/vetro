import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Rejections that nobody signed", .loopbackNetwork, .serialized, .timeLimit(.minutes(1)))
struct ForgedRejectionTests {
    @Test(
        "A forged rejection of a pairing is only a failed route [control:forged-rejection-is-a-route]",
        arguments: [
            HandshakeRejectionCode.peerPersistenceFailed,
            .manualVerificationDenied,
            .quickTunnelApprovalDenied
        ]
    )
    func forgedRejectionFailsOnlyItsRoute(code: HandshakeRejectionCode) async throws {
        let quic = try await startSpoofedPlaintextQuicRejector(code: code)
        defer { quic.cancel() }
        let webSocket = try await startSpoofedPlaintextWSSRejector(code: code)
        defer { webSocket.cancel() }
        let hostPublicKey = NoisePrivateKey().publicKey
        let preSharedKey = NoisePreSharedKey.generate()

        await #expect(throws: NetworkAdapterError.unverifiedHandshakeRejection(code)) {
            _ = try await ClientQuicTransport().pair(
                host: "127.0.0.1",
                port: quic.port,
                hostPublicKey: hostPublicKey,
                preSharedKey: preSharedKey
            )
        }
        await #expect(throws: NetworkAdapterError.unverifiedHandshakeRejection(code)) {
            _ = try await ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey()).pair(
                endpoint: DualWebSocketEndpoint(loopbackPort: webSocket.port),
                hostPublicKey: hostPublicKey,
                ticketID: PairingTicket.deriveTicketID(from: preSharedKey),
                preSharedKey: preSharedKey,
                timeoutSeconds: 5.0
            )
        }
    }

    @Test("A Mac that cannot read its saved devices says so inside the encryption [control:host-decision-is-signed]")
    func failedReadOfThePeersIsSigned() async throws {
        let hostKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: UnreadablePeerStore())
        let quicServer = HostQuicServer(arbiter: arbiter)
        let webSocketServer = HostDualWebSocketServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        let webSocketPort = try await webSocketServer.listen(port: 0)
        defer {
            Task {
                await quicServer.stop()
                await webSocketServer.stop()
            }
        }
        let expected = NetworkAdapterError.from(rejectionCode: .peerPersistenceFailed)

        await #expect(throws: expected) {
            _ = try await ClientQuicTransport().connect(
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostKey.publicKey
            )
        }
        await #expect(throws: expected) {
            _ = try await ClientQuicTransport().sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostKey.publicKey
            )
        }
        await #expect(throws: expected) {
            _ = try await ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey()).probe(
                endpoint: DualWebSocketEndpoint(loopbackPort: webSocketPort),
                hostPublicKey: hostKey.publicKey
            )
        }
    }
}

private struct UnreadablePeerStore: PeerStore {
    private static let failure = NetworkAdapterError.peerPersistenceFailed("read peers")

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        throw Self.failure
    }

    func savePeer(_: PairedPeer) async throws(NetworkAdapterError) {
        throw Self.failure
    }

    func updateTailnetNodeID(
        _: TailnetStableNodeID,
        ofPeerWith _: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        throw Self.failure
    }

    func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        throw Self.failure
    }

    func revokePeer(publicKey _: NoisePublicKey) async throws(NetworkAdapterError) {
        throw Self.failure
    }

    func containsPeer(publicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        throw Self.failure
    }
}
