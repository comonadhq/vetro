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

    var hasWaiter: Bool {
        state.withLock { !$0.waiters.isEmpty }
    }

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
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let tcpParams = NWParameters(tls: nil, tcp: tcpOptions)
        tcpParams.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let tcpListener = try NWListener(using: tcpParams)
        let tcpSlot = BoundedAsyncSlot<NWConnection>()
        tcpListener.newConnectionHandler = { conn in
            tcpSlot.deliver(conn)
        }
        let tcpPort = try await startListenerAndAwaitPort(tcpListener, queue: queue)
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

    func assertQuicRejectionHelperReturnsFalseOnReady() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = makeArbiter(hostKey: hostKey, peers: [clientKey.publicKey], handshakeTimeoutSeconds: 5.0)
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let nwPort = try #require(NWEndpoint.Port(rawValue: quicPort))
        let channel = try await client.openReadyStreamChannel(
            to: .hostPort(host: .ipv4(.loopback), port: nwPort),
            lifetime: CompositeSocketLifetime(),
            connectTimeoutSeconds: 2.0
        )
        defer { Task { await channel.close() } }
        var initiator = try await client.makeInitiator(
            pattern: .ik,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: nil
        )
        let msg1 = try await client.writeInitiatorMessage1(&initiator, payload: Data())
        let wire = try HandshakeClientMessage.powerAction(noiseMessage1: msg1).encode()
        try await channel.sendRaw(wire)
        let response = try await HandshakeServerResponse.read(from: channel)
        guard case let .accepted(msg2) = response else {
            Issue.record("Expected accepted message2 for positive control")
            return
        }
        var session = try await client.finishInitiatorHandshake(&initiator, message2: msg2)
        let confirm = try await client.encryptHandshakeMessage(
            &session,
            plaintext: HandshakeConfirmation.powerActionClientTag
        )
        try await channel.sendLengthPrefixedCiphertext(confirm)
        let treatedAsRejected = await ShortPowerDoSTestHelpers.waitForQuicCloseOrRejection(
            on: channel,
            timeoutSeconds: 1.5
        )
        #expect(treatedAsRejected == false)
    }

    func assertWebSocketRejectionHelperReturnsFalseOnSplitReady() async throws {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.dos.splitready")
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let tcpParams = NWParameters(tls: nil, tcp: tcpOptions)
        tcpParams.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let tcpListener = try NWListener(using: tcpParams)
        let tcpSlot = BoundedAsyncSlot<NWConnection>()
        tcpListener.newConnectionHandler = { conn in tcpSlot.deliver(conn) }
        let tcpPort = try await startListenerAndAwaitPort(tcpListener, queue: queue)
        defer { tcpListener.cancel() }

        let clientTCP = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: tcpPort)
        defer { clientTCP.cancel() }
        let serverTCP = try await tcpSlot.nextValue(timeoutSeconds: 2.0)
        try await waitUntilConnectionReady(serverTCP, queue: queue)
        defer { serverTCP.cancel() }

        let readyPayload = try HandshakeFinalResponse.ready(encryptedAck: Data(repeating: 0xAB, count: 32)).encode()
        let fullFrame = try WebSocketFrameCodec.encodeFrame(opcode: .binary, payload: readyPayload)
        let prefix = Data(fullFrame.prefix(3))
        let suffix = Data(fullFrame.dropFirst(3))
        let sendTask = Task {
            try await ShortPowerDoSTestHelpers.sendRawData(prefix, on: serverTCP)
            try await Task.sleep(for: .milliseconds(25))
            try await ShortPowerDoSTestHelpers.sendRawData(suffix, on: serverTCP)
        }
        let treatedAsRejected = await ShortPowerDoSTestHelpers.waitForRejectionOrEOF(
            on: clientTCP,
            timeoutSeconds: 1.5
        )
        try await sendTask.value
        #expect(treatedAsRejected == false)

        try await assertCancelProbeControls(tcpPort: tcpPort, tcpSlot: tcpSlot)
        try await assertBoundedSlotRespectsTimeoutAndCancellation()
    }

    private func assertCancelProbeControls(
        tcpPort: UInt16,
        tcpSlot: BoundedAsyncSlot<NWConnection>
    ) async throws {
        let uncancelledClient = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: tcpPort)
        defer { uncancelledClient.cancel() }
        let uncancelledServer = try await tcpSlot.nextValue(timeoutSeconds: 2.0)
        defer { uncancelledServer.forceCancel() }
        let falselyReportedCancelled = await ShortPowerDoSTestHelpers.verifyRejectedConnectionWasCancelledUnstarted(
            uncancelledServer
        )
        #expect(falselyReportedCancelled == false)

        let remoteClosedClient = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: tcpPort)
        let remoteClosedServer = try await tcpSlot.nextValue(timeoutSeconds: 2.0)
        defer { remoteClosedServer.forceCancel() }
        remoteClosedClient.forceCancel()
        let clientCancelled = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 1.0) {
            if case .cancelled = remoteClosedClient.state { true } else { false }
        }
        #expect(clientCancelled)
        let falselyReportedOnRemoteClose = await ShortPowerDoSTestHelpers
            .verifyRejectedConnectionWasCancelledUnstarted(remoteClosedServer)
        #expect(falselyReportedOnRemoteClose == false)

        let cancelledClient = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: tcpPort)
        defer { cancelledClient.cancel() }
        let cancelledServer = try await tcpSlot.nextValue(timeoutSeconds: 2.0)
        cancelledServer.forceCancel()
        let reportedCancelled = await ShortPowerDoSTestHelpers.verifyRejectedConnectionWasCancelledUnstarted(
            cancelledServer
        )
        #expect(reportedCancelled == true)

        let delayedClient = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: tcpPort)
        defer { delayedClient.cancel() }
        let delayedServer = try await tcpSlot.nextValue(timeoutSeconds: 2.0)
        delayedServer.forceCancel()
        let pathDetached = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 1.0) {
            delayedServer.currentPath == nil
        }
        #expect(pathDetached)
        let reportedAfterPathDetach = await ShortPowerDoSTestHelpers.verifyRejectedConnectionWasCancelledUnstarted(
            delayedServer
        )
        #expect(reportedAfterPathDetach == true)
    }

    private func assertBoundedSlotRespectsTimeoutAndCancellation() async throws {
        let emptySlot = BoundedAsyncSlot<Int>()
        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            _ = try await emptySlot.nextValue(timeoutSeconds: 0.05)
        }
        #expect(emptySlot.hasWaiter == false)

        let cancelSlot = BoundedAsyncSlot<Int>()
        let waitTask = Task {
            try await cancelSlot.nextValue(timeoutSeconds: 5.0)
        }
        let registered = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 1.0) {
            cancelSlot.hasWaiter
        }
        #expect(registered)
        let cancelStart = ContinuousClock.now
        waitTask.cancel()
        await #expect(throws: NetworkAdapterError.connectionClosed) {
            _ = try await waitTask.value
        }
        #expect(ContinuousClock.now - cancelStart < .seconds(1.0))
        #expect(cancelSlot.hasWaiter == false)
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
            payloadCount: 0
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
