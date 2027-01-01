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

    @Test("An answer about a tunnel counts only through the tunnel [control:tunnel-answer-outside]")
    func tunnelAnswerCountsOnlyThroughTheTunnel() async throws {
        let quic = try await startSpoofedPlaintextQuicRejector(code: .quickTunnelUnavailable)
        defer { quic.cancel() }
        let webSocket = try await startSpoofedPlaintextWSSRejector(code: .quickTunnelUnavailable)
        defer { webSocket.cancel() }
        let hostPublicKey = NoisePrivateKey().publicKey

        await #expect(throws: NetworkAdapterError.unverifiedHandshakeRejection(.quickTunnelUnavailable)) {
            _ = try await ClientQuicTransport().connect(
                host: "127.0.0.1",
                port: quic.port,
                hostPublicKey: hostPublicKey
            )
        }
        await #expect(throws: NetworkAdapterError.quickTunnelExpired) {
            _ = try await ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey()).probe(
                endpoint: DualWebSocketEndpoint(loopbackPort: webSocket.port),
                hostPublicKey: hostPublicKey
            )
        }
    }

    @Test(
        "An answer about Tailscale counts only over Tailscale [control:tailscale-answer-outside]",
        arguments: [HandshakeRejectionCode.tailscalePeerDenied, .tailscaleLocalAPIUnavailable]
    )
    func tailscaleAnswerCountsOnlyOverTailscale(code: HandshakeRejectionCode) async throws {
        let address = try await startSpoofedPlaintextQuicRejector(code: code)
        defer { address.cancel() }
        let key = NoisePrivateKey().publicKey
        let clientKey = NoisePrivateKey()
        let endpoint = QuicDialEndpoint(host: "127.0.0.1", port: address.port)
        let power = ShortPowerActionClient(clientStaticKey: clientKey, tailnetDialEndpoint: { _ in endpoint })
        let check = ConnectionCheckEngine(
            tailnetDialEndpoint: { _ in endpoint },
            probeQUIC: { host, port, hostKey, seconds throws(NetworkAdapterError) in
                try await ClientQuicTransport(clientStaticKey: clientKey)
                    .probe(host: host, port: port, hostPublicKey: hostKey, timeoutSeconds: seconds)
                    .latencyMs
            }
        )
        let local = TransportRoute.localNetwork(host: "127.0.0.1", port: address.port)
        let tailnet = try TransportRoute.tailnet(TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net"))
        let forged = ConnectionCheckEngine.status(of: .unverifiedHandshakeRejection(code))
        let real = ConnectionCheckEngine.status(of: .from(rejectionCode: code))

        #expect(await check.diagnoseRoute(local, hostPublicKey: key, timeoutSeconds: 5).status == forged)
        #expect(await check.diagnoseRoute(tailnet, hostPublicKey: key, timeoutSeconds: 5).status == real)
        #expect(await power.sendPowerAction(.lock, routes: [local], hostPublicKey: key) == Self.outcome(of: forged))
        #expect(await power.sendPowerAction(.lock, routes: [tailnet], hostPublicKey: key) == Self.outcome(of: real))
        #expect(forged != real)
    }

    private static func outcome(of status: RouteDiagnosticStatus) -> ShortPowerActionOutcome? {
        switch status {
        case let .unreachable(reason): .unreachable(reason)
        case let .peerDeniedByHost(detail): .peerDeniedByHost(detail: detail)
        case .reachable, .authFailed: nil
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

    @Test("A Mac that updates ends the connection and names no reason [control:update-names-no-reason]")
    func updatingMacNamesNoReason() async throws {
        let hostKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: InMemoryPeerStore())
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
        await arbiter.startUpdate()

        let quicError = await #expect(throws: NetworkAdapterError.self) {
            _ = try await ClientQuicTransport().connect(
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostKey.publicKey
            )
        }
        let webSocketError = await #expect(throws: NetworkAdapterError.self) {
            _ = try await ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey()).connect(
                endpoint: DualWebSocketEndpoint(loopbackPort: webSocketPort),
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 5
            )
        }
        #expect(quicError?.isAddressReachabilityFailure == true, "\(String(describing: quicError))")
        #expect(webSocketError?.isAddressReachabilityFailure == true, "\(String(describing: webSocketError))")
    }

    @Test("A pairing leaves an address that never answers [control:silent-address-ends]")
    func silentAddressEndsAtTheAnswerLimit() async throws {
        let address = try await SilentAddress.make()
        defer { address.listener.cancel() }
        let started = ContinuousClock.now

        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            _ = try await ClientQuicTransport(answerTimeoutSeconds: 0.2).pair(
                host: "127.0.0.1",
                port: address.port,
                hostPublicKey: NoisePrivateKey().publicKey,
                preSharedKey: .generate()
            )
        }
        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(!address.accepted.isEmpty)
    }

    @Test("A connection with its own limit does not end at the limit of a pairing")
    func ownLimitOfAConnectionStays() async throws {
        let address = try await SilentAddress.make()
        defer { address.listener.cancel() }
        let started = ContinuousClock.now

        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            _ = try await ClientQuicTransport(answerTimeoutSeconds: 0.05).connect(
                host: "127.0.0.1",
                port: address.port,
                hostPublicKey: NoisePrivateKey().publicKey,
                timeoutSeconds: 0.25
            )
        }
        #expect(ContinuousClock.now - started >= .milliseconds(250))
    }
}

private extension HostSessionArbiter {
    func startUpdate() {
        isRejectingNewSessionsForUpdate = true
    }
}

private final class SilentAddress: Sendable {
    let listener: NWListener
    let port: UInt16
    let accepted: AcceptedConnections

    private init(listener: NWListener, port: UInt16, accepted: AcceptedConnections) {
        self.listener = listener
        self.port = port
        self.accepted = accepted
    }

    static func make() async throws -> SilentAddress {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.silent-quic")
        let listener = try NWListener(using: makeHostQuicParameters(), on: .any)
        let accepted = AcceptedConnections()
        listener.newConnectionHandler = { connection in
            accepted.append(connection)
            connection.start(queue: queue)
        }
        let port = try await startListenerAndAwaitPort(listener, queue: queue)
        return SilentAddress(listener: listener, port: port, accepted: accepted)
    }
}

private final class AcceptedConnections: Sendable {
    private let connections = Mutex<[NWConnection]>([])

    var isEmpty: Bool {
        connections.withLock(\.isEmpty)
    }

    func append(_ connection: NWConnection) {
        connections.withLock { $0.append(connection) }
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
