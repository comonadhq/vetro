import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

private typealias ConfirmationOutcome = Result<Data, NetworkAdapterError>

private final class BoundedAsyncSlot<Value: Sendable>: Sendable {
    private struct State {
        var queue: [Value] = []
        var waiters: [(id: UUID, continuation: CheckedContinuation<Value, any Error>)] = []
    }

    private let state = Mutex(State())

    func deliver(_ value: Value) {
        let waiter: CheckedContinuation<Value, any Error>? = state.withLock { box in
            if !box.waiters.isEmpty {
                return box.waiters.removeFirst().continuation
            }
            box.queue.append(value)
            return nil
        }
        waiter?.resume(returning: value)
    }

    func nextValue(timeoutSeconds: TimeInterval = 2.0) async throws(NetworkAdapterError) -> Value {
        let lifetime = CompositeSocketLifetime()
        return try await withSocketDeadline(
            deadlineFromNow(seconds: timeoutSeconds),
            lifetime: lifetime
        ) {
            try await self.awaitNextValue(lifetime: lifetime)
        }
    }

    private func awaitNextValue(lifetime: CompositeSocketLifetime) async throws -> Value {
        let waiterID = UUID()
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Value, any Error>) in
            let existing: Value? = state.withLock { box in
                if !box.queue.isEmpty {
                    return box.queue.removeFirst()
                }
                box.waiters.append((id: waiterID, continuation: cont))
                return nil
            }
            if let existing {
                cont.resume(returning: existing)
                return
            }
            lifetime.register(abort: {
                self.abortWaiter(id: waiterID)
            })
        }
    }

    private func abortWaiter(id: UUID) {
        let pending: CheckedContinuation<Value, any Error>? = state.withLock { box in
            guard let index = box.waiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return box.waiters.remove(at: index).continuation
        }
        pending?.resume(throwing: CancellationError())
    }
}

extension ShortNoisePowerActionDoSBoundsTests {
    func assertDirectQuicConfirmationRejects129Bytes() async throws {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.dos.confirm129.quic")
        let params = try makeHostQuicParameters()
        let quicListener = try NWListener(using: params, on: .any)
        let outcomeSlot = BoundedAsyncSlot<ConfirmationOutcome>()
        quicListener.newConnectionHandler = { connection in
            Task {
                let outcome = await Self.readSingleQuicConfirmation(connection: connection, queue: queue)
                outcomeSlot.deliver(outcome)
            }
        }
        let quicPort = try await startListenerAndAwaitPort(quicListener, queue: queue)
        defer { quicListener.cancel() }

        let client = ClientQuicTransport(clientStaticKey: NoisePrivateKey())
        let nwQuicPort = try #require(NWEndpoint.Port(rawValue: quicPort))
        let clientChannel = try await client.openReadyStreamChannel(
            to: .hostPort(host: .ipv4(.loopback), port: nwQuicPort),
            lifetime: CompositeSocketLifetime(),
            connectTimeoutSeconds: 2.0
        )
        defer { Task { await clientChannel.close() } }
        try await clientChannel.sendLengthPrefixedCiphertext(Data(repeating: 0xCC, count: 129))

        let serverResult = try await outcomeSlot.nextValue(timeoutSeconds: 2.0)
        #expect(serverResult == .failure(.messageTooLarge(maxBytes: 128, actual: 129)))
    }

    func assertDirectDualWSSConfirmationRejects129Bytes() async throws {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.dos.confirm129.wss")
        let tcpSlot = BoundedAsyncSlot<NWConnection>()
        let (tcpListener, tcpPort) = try await Self.startTCPListener(deliveringTo: tcpSlot, queue: queue)
        defer { tcpListener.cancel() }

        let singleFrame = try WebSocketFrameCodec.encodeFrame(
            opcode: .binary,
            payload: Data(repeating: 0xDD, count: 129),
            maskKey: [0x01, 0x02, 0x03, 0x04]
        )
        try await assertDualWSSFrameRejected129(singleFrame, port: tcpPort, slot: tcpSlot, queue: queue)

        let part1 = try WebSocketFrameCodec.encodeFrame(
            opcode: .binary,
            payload: Data(repeating: 0xEE, count: 65),
            fin: false,
            maskKey: [0x01, 0x02, 0x03, 0x04]
        )
        let part2 = try WebSocketFrameCodec.encodeFrame(
            opcode: .continuation,
            payload: Data(repeating: 0xFF, count: 64),
            fin: true,
            maskKey: [0x05, 0x06, 0x07, 0x08]
        )
        try await assertDualWSSFrameRejected129(part1 + part2, port: tcpPort, slot: tcpSlot, queue: queue)
    }

    @Test("A valid Ready is no rejection, over QUIC and in two parts of a WebSocket frame")
    func validReadyIsNoRejection() async throws {
        let wait: TimeInterval = 5
        for isRejection in [takesQuicReadyAsRejection, takesSplitWebSocketReadyAsRejection] {
            let start = ContinuousClock.now
            #expect(try await isRejection(wait) == false)
            #expect(ContinuousClock.now - start < .seconds(wait))
        }
    }

    private func takesQuicReadyAsRejection(timeoutSeconds: TimeInterval) async throws -> Bool {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = makeArbiter(hostKey: hostKey, peers: [clientKey.publicKey], handshakeTimeoutSeconds: 5.0)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let channel = try await client.openReadyStreamChannel(
            to: .hostPort(host: .ipv4(.loopback), port: #require(NWEndpoint.Port(rawValue: port))),
            lifetime: CompositeSocketLifetime(),
            connectTimeoutSeconds: 2.0
        )
        defer { Task { await channel.close() } }
        var initiator = try await client.makeInitiator(
            pattern: .ik,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: nil
        )
        let message1 = try await client.writeInitiatorMessage1(&initiator, payload: Data())
        try await channel.sendRaw(HandshakeClientMessage.powerAction(noiseMessage1: message1).encode())
        guard case let .accepted(message2) = try await HandshakeServerResponse.read(from: channel) else {
            throw NetworkAdapterError.connectionClosed
        }
        var session = try await client.finishInitiatorHandshake(&initiator, message2: message2)
        try await channel.sendLengthPrefixedCiphertext(client.encryptHandshakeMessage(
            &session,
            plaintext: HandshakeConfirmation.powerActionClientTag
        ))
        return await ShortPowerDoSTestHelpers.waitForQuicCloseOrRejection(
            on: channel,
            timeoutSeconds: timeoutSeconds
        )
    }

    private func takesSplitWebSocketReadyAsRejection(timeoutSeconds: TimeInterval) async throws -> Bool {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.dos.splitready")
        let accepted = BoundedAsyncSlot<NWConnection>()
        let (listener, port) = try await Self.startTCPListener(deliveringTo: accepted, queue: queue)
        defer { listener.cancel() }
        let client = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: port)
        defer { client.cancel() }
        let server = try await accepted.nextValue()
        try await waitUntilConnectionReady(server, queue: queue)
        defer { server.cancel() }

        let ready = try HandshakeFinalResponse.ready(encryptedAck: Data(repeating: 0xAB, count: 32)).encode()
        let frame = try WebSocketFrameCodec.encodeFrame(opcode: .binary, payload: ready)
        async let isRejection = ShortPowerDoSTestHelpers.waitForRejectionOrEOF(
            on: client,
            timeoutSeconds: timeoutSeconds
        )
        try await ShortPowerDoSTestHelpers.sendRawData(frame.prefix(3), on: server)
        try await Task.sleep(for: .milliseconds(25))
        try await ShortPowerDoSTestHelpers.sendRawData(frame.dropFirst(3), on: server)
        return await isRejection
    }

    private static func startTCPListener(
        deliveringTo accepted: BoundedAsyncSlot<NWConnection>,
        queue: DispatchQueue
    ) async throws -> (NWListener, port: UInt16) {
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: options)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { accepted.deliver($0) }
        return try await (listener, startListenerAndAwaitPort(listener, queue: queue))
    }

    func assertQuicOversizedConfirmationRejectedFast(
        port: UInt16,
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey,
        declaredLength: UInt32,
        bodyBytes: Data
    ) async throws {
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let endpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        let lifetime = CompositeSocketLifetime()
        let channel = try await client.openReadyStreamChannel(
            to: endpoint,
            lifetime: lifetime,
            connectTimeoutSeconds: 2.0
        )
        defer { Task { await channel.close() } }
        var initiator = try await client.makeInitiator(pattern: .ik, hostPublicKey: hostPublicKey, preSharedKey: nil)
        let msg1 = try await client.writeInitiatorMessage1(&initiator, payload: Data())
        let header = try HandshakeClientMessage.powerAction(noiseMessage1: msg1).encode()
        try await channel.sendRaw(header)
        let response = try await HandshakeServerResponse.read(from: channel)
        guard case .accepted = response else {
            Issue.record("Expected accepted message2 before oversized confirmation")
            return
        }
        var oversizedPacket = Data(bigEndianUInt32(declaredLength))
        oversizedPacket.append(bodyBytes)
        let start = ContinuousClock.now
        try await channel.sendRaw(oversizedPacket)
        let rejected = await ShortPowerDoSTestHelpers.waitForQuicCloseOrRejection(on: channel, timeoutSeconds: 1.5)
        #expect(rejected)
        #expect(ContinuousClock.now - start < .seconds(1.5))
    }

    func assertDualWSSOversizedConfirmationRejectedFast(
        port: UInt16,
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey,
        declaredLength: Int,
        bodyBytes: Data
    ) async throws {
        let conn = try await ShortPowerDoSTestHelpers.openUpgradedLoopbackWebSocket(
            port: port,
            path: HostDualWebSocketServer.controlPath
        )
        defer { conn.cancel() }
        let msg1 = try makeValidPowerActionMessage1(
            clientKey: clientKey,
            hostPublicKey: hostPublicKey,
            payloadCount: 0,
            over: .cloudflareNamedTunnel
        )
        let wire = try HandshakeClientMessage.powerAction(noiseMessage1: msg1).encode()
        let wsMsg1 = try WebSocketFrameCodec.encodeFrame(
            opcode: .binary,
            payload: wire,
            maskKey: [0x11, 0x22, 0x33, 0x44]
        )
        try await ShortPowerDoSTestHelpers.sendRawData(wsMsg1, on: conn)
        let serverFrame = try await ShortPowerDoSTestHelpers.receiveSingleServerWebSocketFrame(
            on: conn,
            timeoutSeconds: 2.0
        )
        let response = try HandshakeServerResponse.decode(serverFrame.payload)
        guard case .accepted = response else {
            Issue.record("Expected Dual-WSS accepted message2 before oversized confirmation")
            return
        }
        let oversizedConfirm = ShortPowerDoSTestHelpers.makeTruncatedMaskedBinaryFrame(
            declaredLength: declaredLength,
            bodyPrefix: bodyBytes
        )
        let start = ContinuousClock.now
        try await ShortPowerDoSTestHelpers.sendRawData(oversizedConfirm, on: conn)
        let rejected = await ShortPowerDoSTestHelpers.waitForRejectionOrEOF(on: conn, timeoutSeconds: 1.5)
        #expect(rejected)
        #expect(ContinuousClock.now - start < .seconds(1.5))
    }

    func sendRawQuicPowerActionHeader(rawWire: Data, port: UInt16) async throws -> RawPowerHeaderOutcome {
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let client = ClientQuicTransport(clientStaticKey: NoisePrivateKey())
        let endpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        let lifetime = CompositeSocketLifetime()
        let channel = try await client.openReadyStreamChannel(
            to: endpoint,
            lifetime: lifetime,
            connectTimeoutSeconds: 2.0
        )
        defer { Task { await channel.close() } }
        try await channel.sendRaw(rawWire)
        do throws(NetworkAdapterError) {
            let response = try await HandshakeServerResponse.read(from: channel)
            switch response {
            case .accepted:
                return .accepted
            case .rejected(.authenticationFailed):
                return .rejectedBeforeNoise
            case .rejected:
                return .unexpected
            }
        } catch {
            switch error {
            case .connectionClosed, .connectionFailed:
                return .rejectedBeforeNoise
            default:
                return .unexpected
            }
        }
    }

    func sendRawDualWSSPowerActionHeader(rawWire: Data, port: UInt16) async throws -> RawPowerHeaderOutcome {
        let conn = try await ShortPowerDoSTestHelpers.openUpgradedLoopbackWebSocket(
            port: port,
            path: HostDualWebSocketServer.controlPath
        )
        defer { conn.cancel() }
        let frame = try WebSocketFrameCodec.encodeFrame(
            opcode: .binary,
            payload: rawWire,
            maskKey: [0x12, 0x34, 0x56, 0x78]
        )
        try await ShortPowerDoSTestHelpers.sendRawData(frame, on: conn)
        do {
            let reply = try await ShortPowerDoSTestHelpers.receiveSingleServerWebSocketFrame(
                on: conn,
                timeoutSeconds: 2.0
            )
            let response = try HandshakeServerResponse.decode(reply.payload)
            switch response {
            case .accepted:
                return .accepted
            case .rejected(.authenticationFailed):
                return .rejectedBeforeNoise
            case .rejected:
                return .unexpected
            }
        } catch let error as NetworkAdapterError {
            switch error {
            case .connectionClosed, .connectionFailed:
                return .rejectedBeforeNoise
            default:
                return .unexpected
            }
        } catch {
            return .rejectedBeforeNoise
        }
    }

    private static func readSingleQuicConfirmation(
        connection: NWConnection,
        queue: DispatchQueue
    ) async -> ConfirmationOutcome {
        do throws(NetworkAdapterError) {
            try await waitUntilConnectionReady(connection, queue: queue)
            let channel = QuicStreamChannel(connection: connection)
            defer { Task { await channel.close() } }
            let bytes = try await channel.readHandshakeConfirmation()
            return .success(bytes)
        } catch {
            connection.cancel()
            return .failure(error)
        }
    }

    private func assertDualWSSFrameRejected129(
        _ wireBytes: Data,
        port: UInt16,
        slot: BoundedAsyncSlot<NWConnection>,
        queue: DispatchQueue
    ) async throws {
        let clientTCP = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: port)
        defer { clientTCP.cancel() }
        let serverTCP = try await slot.nextValue(timeoutSeconds: 2.0)
        try await waitUntilConnectionReady(serverTCP, queue: queue)
        let serverStream = LoopbackWebSocketStream(connection: serverTCP, queue: queue)
        let serverControlChannel = DualWebSocketControlChannel(stream: serverStream)
        defer { Task { await serverControlChannel.close() } }

        try await ShortPowerDoSTestHelpers.sendRawData(wireBytes, on: clientTCP)
        await #expect(throws: NetworkAdapterError.messageTooLarge(maxBytes: 128, actual: 129)) {
            _ = try await serverControlChannel.readHandshakeConfirmation()
        }
    }
}
