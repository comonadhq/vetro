import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("QUIC Dials by Host Name", .loopbackNetwork, .timeLimit(.minutes(1)))
struct QuicHostNameDialTests {
    @Test(
        "Two QUIC dials by localhost connect on a former Client port to a Host on one loopback address",
        arguments: LoopbackAddress.allCases
    )
    func twoLocalhostDialsConnectToOneLoopbackAddressOnFormerClientPort(address: LoopbackAddress) async throws {
        try await expectTwoDialsConnectOnFormerClientPort(
            toward: .name("localhost", nil),
            earlierClientDial: address.host,
            hostListeningOnlyOn: address
        )
    }

    @Test(
        "Two QUIC dials by an IP literal host name connect on a former Client port [control:quic-host-name-dial]",
        arguments: [NWEndpoint.Host.name("127.0.0.1", nil), .name("::1", nil)]
    )
    func twoIPLiteralNameDialsConnectOnFormerClientPort(host: NWEndpoint.Host) async throws {
        try await expectTwoDialsConnectOnFormerClientPort(toward: host, earlierClientDial: host)
    }
}

enum LoopbackAddress: String, CaseIterable, Sendable {
    case ipv4 = "127.0.0.1"
    case ipv6 = "::1"

    var host: NWEndpoint.Host {
        switch self {
        case .ipv4:
            .ipv4(.loopback)
        case .ipv6:
            .ipv6(.loopback)
        }
    }
}

private final class DialSources: Sendable {
    private let recorded = Mutex<Set<String?>>([])

    var addresses: Set<String?> {
        recorded.withLock { $0 }
    }

    func record(_ connection: NWConnection) -> String? {
        let address = TailscaleAddressClassifier.extractRemoteIPAddress(from: connection.endpoint)
        recorded.withLock { _ = $0.insert(address) }
        return address
    }
}

private func expectTwoDialsConnectOnFormerClientPort(
    toward host: NWEndpoint.Host,
    earlierClientDial earlierClientHost: NWEndpoint.Host,
    hostListeningOnlyOn loopback: LoopbackAddress? = nil
) async throws {
    let hostKey = NoisePrivateKey()
    let clientKey = NoisePrivateKey()
    let peerStore = InMemoryPeerStore(initialPeers: [
        PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
    ])
    let earlierHost = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
    let earlierPort = try await earlierHost.listen(port: 0)
    let formerClientPort = try await dialAndReleaseLocalPort(toward: earlierClientHost, port: earlierPort)
    await earlierHost.stop()

    let dialSources = DialSources()
    let server = HostQuicServer(
        arbiter: HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore),
        configuration: HostQuicConfiguration(),
        ingress: .network(remoteAddress: { dialSources.record($0) }, localHost: loopback?.host)
    )
    let port = try await server.listen(port: formerClientPort)
    let endpoint = try NWEndpoint.hostPort(host: host, port: #require(NWEndpoint.Port(rawValue: port)))
    let session = ClientQuicTransport(clientStaticKey: clientKey)
    _ = try await session.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
    let activeSessionID = try #require(await server.activeSessionID)

    let probe = ClientQuicTransport(clientStaticKey: clientKey)
    _ = try await probe.probe(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
    #expect(await server.activeSessionID == activeSessionID)
    if let loopback {
        #expect(dialSources.addresses == [loopback.rawValue])
    }

    await probe.close()
    await session.close()
    await server.stop()
    await server.arbiter.stopAll()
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
