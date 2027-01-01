import Foundation
import Network
import Testing
@testable import NetworkAdapters

private struct TCPServer {
    let listener: NWListener
    let port: UInt16
    let accepted: AsyncStream<NWConnection>

    init(port: UInt16, noDelay: Bool) async throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = noDelay
        let parameters = NWParameters(tls: nil, tcp: tcp)
        let localPort = NWEndpoint.Port(rawValue: port) ?? .any
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: localPort)
        listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.former-port-server")
        let (accepted, arrivals) = AsyncStream<NWConnection>.makeStream()
        self.accepted = accepted
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            arrivals.yield(connection)
        }
        self.port = try await startListenerAndAwaitPort(listener, queue: queue)
    }

    func acceptedConnection() async throws -> NWConnection {
        var arrivals = accepted.makeAsyncIterator()
        return try #require(await arrivals.next())
    }

    func stop() async {
        await cancelListener(listener).value
    }
}

@Suite("TCP dials of the network tests", .loopbackNetwork, .timeLimit(.minutes(1)))
struct LoopbackTCPDialTests {
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.former-port-dial")

    @Test(
        "Two TCP dials connect to a server on a former client port [control:loopback-tcp-former-port]",
        arguments: [false, true]
    )
    func twoDialsConnectOnAFormerClientPort(noDelay: Bool) async throws {
        let server = try await serverOnAFormerClientPort(noDelay: noDelay)

        for _ in 0 ..< 2 {
            let dial = try loopbackTCPConnection(toPort: server.port, noDelay: noDelay)
            try await waitUntilConnectionReady(dial, queue: queue)
            dial.cancel()
        }

        await server.stop()
    }

    private func serverOnAFormerClientPort(noDelay: Bool) async throws -> TCPServer {
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            let earlier = try await TCPServer(port: 0, noDelay: noDelay)
            let client = try loopbackTCPConnection(toPort: earlier.port, noDelay: noDelay)
            try await waitUntilConnectionReady(client, queue: queue)
            guard case let .hostPort(_, clientPort) = try #require(client.currentPath?.localEndpoint) else {
                throw NetworkAdapterError.connectionFailed("the client has no local port")
            }
            try await earlier.acceptedConnection().cancel()
            await withCheckedContinuation { continuation in
                client.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in continuation.resume() }
            }
            client.cancel()
            await earlier.stop()
            if let server = try? await TCPServer(port: clientPort.rawValue, noDelay: noDelay) {
                return server
            }
            try #require(ContinuousClock.now < deadline, "Another process has each former client port")
        }
    }
}
