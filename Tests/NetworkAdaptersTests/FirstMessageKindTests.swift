import CryptoNoise
import Foundation
import Network
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("The kind of a first message", .loopbackNetwork, .timeLimit(.minutes(1)))
struct FirstMessageKindTests {
    enum PhoneRequest: CaseIterable {
        case connect
        case check
        case checkOfAnOlderMac
        case status

        var mode: HandshakeWireMode {
            switch self {
            case .connect: .reconnect
            case .check, .checkOfAnOlderMac: .probe
            case .status: .status
            }
        }
    }

    @Test(
        "The Mac refuses a first message when a relay changes its kind [control:first-message-kind]",
        arguments: PhoneRequest.allCases,
        [true, false]
    )
    func changedKindIsRefused(request: PhoneRequest, usesWebSocket: Bool) async throws {
        let keys = PairedKeys()
        let relay = try await usesWebSocket ? MessageRelay.webSocket() : .quic()
        defer { relay.cancel() }
        let sending = Task { await keys.send(request, toPort: relay.port, usesWebSocket: usesWebSocket) }

        let message = try await relay.firstMessage(of: request.mode)
        await sending.value
        let listener = usesWebSocket ? PeerTransportKind.cloudflareNamedTunnel : .localNetwork

        #expect(await keys.errorOfTheMac(for: .reconnect(noiseMessage1: message), on: listener) == (
            request.mode == .reconnect ? .connectionClosed : .noise(.authenticationFailed)
        ))
        #expect(await keys.errorOfTheMac(for: .probe(noiseMessage1: message), on: listener) == (
            request.mode == .probe ? .connectionClosed : .noise(.authenticationFailed)
        ))
        #expect(await keys.errorOfTheMac(for: .status(noiseMessage1: message), on: listener) == (
            request.mode == .status ? .connectionClosed : .noise(.authenticationFailed)
        ))
    }

    @Test("The Mac still opens a first message of an earlier app, which names no kind")
    func messageWithNoKindOpens() async throws {
        let keys = PairedKeys()
        var phone = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: keys.phone,
            remoteStatic: keys.mac.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let message = try phone.writeMessage()

        #expect(await keys.errorOfTheMac(for: .reconnect(noiseMessage1: message)) == .connectionClosed)
        #expect(await keys.errorOfTheMac(for: .probe(noiseMessage1: message)) == .connectionClosed)
        #expect(await keys.errorOfTheMac(for: .status(noiseMessage1: message)) == .noise(.authenticationFailed))
    }
}

private struct PairedKeys {
    let mac = NoisePrivateKey()
    let phone = NoisePrivateKey()

    func send(_ request: FirstMessageKindTests.PhoneRequest, toPort port: UInt16, usesWebSocket: Bool) async {
        do {
            if usesWebSocket {
                try await sendOverWebSocket(request, toPort: port)
            } else {
                try await sendOverQuic(request, toPort: port)
            }
            Issue.record("The relay answers each request with a refusal")
        } catch {
            #expect(error is NetworkAdapterError)
        }
    }

    func errorOfTheMac(
        for message: HandshakeClientMessage,
        on listener: PeerTransportKind = .localNetwork
    ) async -> NetworkAdapterError? {
        let listenerID = UUID()
        let arbiter = HostSessionArbiter(
            hostStaticKey: mac,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: phone.publicKey, pairedAtUnixSeconds: 1000)
            ])
        )
        await arbiter.registerListenerEpoch(1, for: listenerID)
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

    private func sendOverQuic(_ request: FirstMessageKindTests.PhoneRequest, toPort port: UInt16) async throws {
        let client = ClientQuicTransport(clientStaticKey: phone)
        switch request {
        case .connect:
            _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: mac.publicKey)
        case .check:
            _ = try await client.probe(host: "127.0.0.1", port: port, hostPublicKey: mac.publicKey)
        case .checkOfAnOlderMac:
            _ = try await client.sendPowerAction(.lock, host: "127.0.0.1", port: port, hostPublicKey: mac.publicKey)
        case .status:
            _ = try await client.sendShortRequest(
                .status(requestID: UUID()),
                endpoint: client.quicEndpoint(host: "127.0.0.1", port: port),
                hostPublicKey: mac.publicKey,
                timeoutSeconds: 5
            )
        }
    }

    private func sendOverWebSocket(_ request: FirstMessageKindTests.PhoneRequest, toPort port: UInt16) async throws {
        let client = ClientDualWebSocketTransport(clientStaticKey: phone)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        switch request {
        case .connect:
            _ = try await client.connect(endpoint: endpoint, hostPublicKey: mac.publicKey)
        case .check:
            _ = try await client.probe(endpoint: endpoint, hostPublicKey: mac.publicKey)
        case .checkOfAnOlderMac:
            _ = try await client.sendPowerAction(.lock, endpoint: endpoint, hostPublicKey: mac.publicKey)
        case .status:
            _ = try await client.sendShortRequest(
                .status(requestID: UUID()),
                endpoint: endpoint,
                hostPublicKey: mac.publicKey,
                timeoutSeconds: 5
            )
        }
    }
}

private struct MessageRelay {
    private static let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.message-relay")

    let port: UInt16
    private let listener: NWListener
    private let messages: AsyncStream<Data>

    static func quic() async throws -> Self {
        let (messages, seen) = AsyncStream<Data>.makeStream()
        let refusal = try HandshakeServerResponse.rejected(.authenticationFailed).encode()
        return try await start(using: makeHostQuicParameters(), messages: messages) { connection in
            let channel = QuicStreamChannel(connection: connection)
            if let header = try? await channel.readExact(count: 3),
               let body = try? await channel.readExact(count: decodeBigEndianUInt16(header.dropFirst())) {
                seen.yield(header + body)
                try? await channel.sendRaw(refusal)
            }
            await channel.close()
        }
    }

    static func webSocket() async throws -> Self {
        let (messages, seen) = AsyncStream<Data>.makeStream()
        let refusal = try HandshakeServerResponse.rejected(.authenticationFailed).encode()
        return try await start(using: .tcp, messages: messages) { connection in
            let stream = LoopbackWebSocketStream(connection: connection, queue: queue)
            if let request = try? await stream.readHTTPRequest(), let key = request.webSocketKey {
                try? await stream.sendRawBytes(WebSocketHTTPCodec.acceptResponse(forKey: key))
                if let message = try? await stream.readBinaryMessage() {
                    seen.yield(message)
                    try? await stream.sendBinaryMessage(refusal)
                }
            }
            await stream.close()
        }
    }

    func firstMessage(of mode: HandshakeWireMode) async throws -> Data {
        for await bytes in messages {
            switch try HandshakeClientMessage.decode(bytes) {
            case let .reconnect(message) where mode == .reconnect, let .probe(message) where mode == .probe,
                 let .status(message) where mode == .status:
                return message
            case .pairing, .reconnect, .probe, .powerAction, .status, .wordLine:
                continue
            }
        }
        throw NetworkAdapterError.connectionClosed
    }

    func cancel() {
        listener.cancel()
    }

    private static func start(
        using parameters: NWParameters,
        messages: AsyncStream<Data>,
        answer: @escaping @Sendable (NWConnection) async -> Void
    ) async throws -> Self {
        let listener = try NWListener(using: parameters, on: .any)
        listener.newConnectionHandler = { connection in
            Task {
                try? await waitUntilConnectionReady(connection, queue: queue)
                await answer(connection)
            }
        }
        let port = try await startListenerAndAwaitPort(listener, queue: queue)
        return Self(port: port, listener: listener, messages: messages)
    }
}
