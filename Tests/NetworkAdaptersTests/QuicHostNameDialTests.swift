import CryptoNoise
import Foundation
import Network
import Testing
@testable import NetworkAdapters

@Suite("QUIC Dials by Host Name", .timeLimit(.minutes(1)))
struct QuicHostNameDialTests {
    @Test(
        "Two QUIC dials by host name connect on a port that an earlier Client used [control:quic-host-name-dial]",
        arguments: [NWEndpoint.Host.name("127.0.0.1", nil), .name("::1", nil)]
    )
    func twoHostNameDialsConnectOnFormerClientPort(host: NWEndpoint.Host) async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let earlierHost = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let earlierPort = try await earlierHost.listen(port: 0)
        let formerClientPort = try await dialAndReleaseLocalPort(toward: host, port: earlierPort)
        await earlierHost.stop()

        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: formerClientPort)
        let endpoint = try NWEndpoint.hostPort(host: host, port: #require(NWEndpoint.Port(rawValue: port)))
        let session = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await session.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        let activeSessionID = try #require(await server.activeSessionID)

        let probe = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await probe.probe(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        #expect(await server.activeSessionID == activeSessionID)

        await probe.close()
        await session.close()
        await server.stop()
    }
}

func dialAndReleaseLocalPort(toward host: NWEndpoint.Host, port: UInt16) async throws -> UInt16 {
    let queue = DispatchQueue(label: "test.quic.former-client-port")
    let endpoint = try NWEndpoint.hostPort(host: host, port: #require(NWEndpoint.Port(rawValue: port)))
    let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
    try await waitUntilConnectionReady(connection, queue: queue)
    guard case let .hostPort(_, localPort) = try #require(connection.currentPath?.localEndpoint) else {
        throw NetworkAdapterError.connectionFailed("the Client flow has no local port")
    }
    await withCheckedContinuation { (cancelled: CheckedContinuation<Void, Never>) in
        connection.stateUpdateHandler = { state in
            if case .cancelled = state {
                cancelled.resume()
            }
        }
        connection.forceCancel()
    }
    return localPort.rawValue
}
