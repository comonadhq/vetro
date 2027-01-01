import CryptoNoise
import Foundation
import Testing
@testable import NetworkAdapters

@Suite("A first message stays on its transport")
struct TransportSeparationTests {
    @Test(
        "The Mac opens a first message only on the transport that made it [control:transport-separation]",
        arguments: [
            PeerTransportKind.localNetwork,
            .tailscaleDirect,
            .cloudflareNamedTunnel,
            .cloudflareQuickTunnel
        ],
        [HandshakeWireMode.pairing, .reconnect, .probe, .powerAction, .status]
    )
    func firstMessageStaysOnItsTransport(listener: PeerTransportKind, mode: HandshakeWireMode) async throws {
        let refused = NetworkAdapterError.noise(.authenticationFailed)
        let quicError = try await errorOfFirstMessage(from: .quic, mode: mode, on: listener)
        let webSocketError = try await errorOfFirstMessage(from: .dualWebSocket, mode: mode, on: listener)

        #expect((quicError == refused) == listener.isCloudflareTunnel)
        #expect((webSocketError == refused) == !listener.isCloudflareTunnel)
    }

    private enum PhoneTransport {
        case quic
        case dualWebSocket
    }

    private func errorOfFirstMessage(
        from transport: PhoneTransport,
        mode: HandshakeWireMode,
        on listener: PeerTransportKind
    ) async throws -> NetworkAdapterError? {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
            ])
        )
        let listenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: listenerID)
        let ticket = await arbiter.beginPairing(mode: .qrCode)
        let preSharedKey = mode == .pairing ? ticket.preSharedKey : nil
        let pattern: NoisePattern = mode == .pairing ? .ikPSK2 : .ik
        var initiator = switch transport {
        case .quic:
            try await ClientQuicTransport(clientStaticKey: clientKey).makeInitiator(
                pattern: pattern,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: preSharedKey
            )
        case .dualWebSocket:
            try await ClientDualWebSocketTransport(clientStaticKey: clientKey).makeClientHandshakeState(
                pattern: pattern,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: preSharedKey
            )
        }
        let noiseMessage1 = try initiator.writeMessage(payload: mode.sealedKind)
        let message: HandshakeClientMessage = switch mode {
        case .pairing: .pairing(ticketID: ticket.ticketID, noiseMessage1: noiseMessage1)
        case .reconnect: .reconnect(noiseMessage1: noiseMessage1)
        case .probe: .probe(noiseMessage1: noiseMessage1)
        case .powerAction: .powerAction(noiseMessage1: noiseMessage1)
        case .status: .status(noiseMessage1: noiseMessage1)
        case .wordLine: .wordLine(noiseMessage1: noiseMessage1)
        }
        do throws(NetworkAdapterError) {
            _ = try await arbiter.authenticateClientMessage(
                message,
                routeContext: PeerRouteContext(
                    listenerID: listenerID,
                    acceptedEpoch: 1,
                    transportKind: listener,
                    remoteAddress: nil,
                    tailscalePeerIdentity: nil,
                    tailscaleLocalAPIGeneration: nil,
                    requiresQuickTunnelApproval: false
                ),
                on: UnusedPowerActionWireChannel()
            )
            return nil
        } catch {
            return error
        }
    }
}
