import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization

final class PowerActionSubmissionFlag: Sendable {
    private let submitted = Mutex(false)

    func markSubmitted() {
        submitted.withLock { $0 = true }
    }

    var isSubmitted: Bool {
        submitted.withLock { $0 }
    }
}

private struct ShortQUICExchange: Sendable {
    let request: ShortRequest
    let hostPublicKey: NoisePublicKey
    let submission: PowerActionSubmissionFlag
    let canSendFrame: @Sendable () async -> Bool
}

private struct OpenShortExchange: Sendable {
    let channel: QuicStreamChannel
    let session: TransportSession
}

extension ClientQuicTransport {
    public func sendPowerAction(
        _ action: PowerActionKind,
        requestID: UUID = UUID(),
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0,
        replySeconds: TimeInterval? = nil,
        canSendPowerFrame: @escaping @Sendable () async -> Bool = { true }
    ) async throws(NetworkAdapterError) -> PowerActionResult {
        try await sendPowerAction(
            action,
            requestID: requestID,
            endpoint: quicEndpoint(host: host, port: port),
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds,
            replySeconds: replySeconds,
            canSendPowerFrame: canSendPowerFrame
        )
    }

    public func sendPowerAction(
        _ action: PowerActionKind,
        requestID: UUID = UUID(),
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0,
        replySeconds: TimeInterval? = nil,
        canSendPowerFrame: @escaping @Sendable () async -> Bool = { true }
    ) async throws(NetworkAdapterError) -> PowerActionResult {
        let reply = try await sendShortRequest(
            .power(requestID: requestID, action),
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds,
            replySeconds: replySeconds,
            canSendFrame: canSendPowerFrame
        )
        do {
            return try reply.powerActionResult(requestID: requestID, action: action)
        } catch {
            throw .powerActionReplyUncertain(String(describing: error))
        }
    }

    func quicEndpoint(host: String, port: UInt16) throws(NetworkAdapterError) -> NWEndpoint {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw .connectionFailed("invalid port \(port)")
        }
        return .hostPort(host: NWEndpoint.Host(host), port: nwPort)
    }

    func sendShortRequest(
        _ request: ShortRequest,
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval,
        replySeconds: TimeInterval? = nil,
        canSendFrame: @escaping @Sendable () async -> Bool = { true }
    ) async throws(NetworkAdapterError) -> ControlMessage {
        let deadline = deadlineFromNow(seconds: max(0.05, timeoutSeconds))
        let lifetime = CompositeSocketLifetime()
        let submission = PowerActionSubmissionFlag()
        let exchange = ShortQUICExchange(
            request: request,
            hostPublicKey: hostPublicKey,
            submission: submission,
            canSendFrame: canSendFrame
        )
        do throws(NetworkAdapterError) {
            let open = try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
                try await self.open(exchange, endpoint: endpoint, lifetime: lifetime)
            }
            let replyDeadline = deadlineFromNow(seconds: max(0.05, replySeconds ?? timeoutSeconds))
            return try await withSocketDeadline(replyDeadline, lifetime: lifetime) { [self] in
                try await self.finish(exchange, on: open)
            }
        } catch {
            if submission.isSubmitted {
                throw .powerActionReplyUncertain("\(error)")
            }
            if error == .noise(.authenticationFailed) {
                try await requirePowerPermission(canSendFrame)
                try await checkOlderHostQuickPowerSupport(
                    endpoint: endpoint,
                    hostPublicKey: hostPublicKey,
                    deadline: deadline
                )
                try await requirePowerPermission(canSendFrame)
                throw .noise(.authenticationFailed)
            }
            throw error
        }
    }

    private func open(
        _ exchange: ShortQUICExchange,
        endpoint: NWEndpoint,
        lifetime: CompositeSocketLifetime
    ) async throws(NetworkAdapterError) -> OpenShortExchange {
        try await requirePowerPermission(exchange.canSendFrame)
        let streamChannel = try await openIsolatedPowerStreamChannel(to: endpoint, lifetime: lifetime)

        do throws(NetworkAdapterError) {
            let session = try await completeShortHandshake(
                exchange.request.mode,
                hostPublicKey: exchange.hostPublicKey,
                on: streamChannel
            )
            return OpenShortExchange(channel: streamChannel, session: session)
        } catch {
            await streamChannel.close()
            throw error
        }
    }

    private func finish(
        _ exchange: ShortQUICExchange,
        on open: OpenShortExchange
    ) async throws(NetworkAdapterError) -> ControlMessage {
        let streamChannel = open.channel
        var session = open.session
        do throws(NetworkAdapterError) {
            let requestBytes = try exchange.request.message.controlFrameBytes()
            let requestCiphertext = try encryptHandshakeMessage(&session, plaintext: requestBytes)
            try await requirePowerPermission(exchange.canSendFrame)
            exchange.submission.markSubmitted()
            try await streamChannel.sendLengthPrefixedCiphertext(requestCiphertext)

            let replyCiphertext = try await streamChannel.readLengthPrefixedCiphertext(
                maxCiphertextBytes: HostSessionArbiter.maxPowerActionCiphertextBytes
            )
            let replyBytes = try decryptHandshakeMessage(&session, ciphertext: replyCiphertext)
            let reply = try ControlMessage(controlFrameBytes: replyBytes)
            await streamChannel.close()
            return reply
        } catch {
            await streamChannel.close()
            throw error
        }
    }

    private func openIsolatedPowerStreamChannel(
        to endpoint: NWEndpoint,
        lifetime: CompositeSocketLifetime
    ) async throws(NetworkAdapterError) -> QuicStreamChannel {
        let parameters = makeClientQuicParameters(to: endpoint, queue: queue)
        let connection = NWConnection(to: endpoint, using: parameters)
        let targetQueue = queue
        lifetime.register(abort: { connection.cancel() })
        do throws(NetworkAdapterError) {
            try await waitUntilConnectionReady(connection, queue: targetQueue)
        } catch {
            connection.cancel()
            throw error
        }
        guard !Task.isCancelled, !lifetime.isAborted else {
            connection.cancel()
            throw .connectionClosed
        }
        let streamChannel = QuicStreamChannel(connection: connection)
        lifetime.register(
            abort: { connection.cancel() },
            waitForClosure: { await streamChannel.close() }
        )
        return streamChannel
    }

    private func completeShortHandshake(
        _ mode: ShortRequestMode,
        hostPublicKey: NoisePublicKey,
        on streamChannel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> TransportSession {
        var initiator = try makeInitiator(pattern: .ik, hostPublicKey: hostPublicKey, preSharedKey: nil)
        let message1 = try writeInitiatorMessage1(&initiator, payload: mode.wireMode.sealedKind)
        let wireHeader = try mode.wireHeader(noiseMessage1: message1).encode()
        try await streamChannel.sendRaw(wireHeader)

        let response = try await HandshakeServerResponse.read(from: streamChannel)
        var session: TransportSession
        switch response {
        case let .rejected(code):
            throw NetworkAdapterError.fromUnverifiedQuicRejectionCode(code)
        case let .accepted(message2):
            session = try finishInitiatorHandshake(&initiator, message2: message2)
        }
        let confirmCiphertext = try encryptHandshakeMessage(
            &session,
            plaintext: mode.clientTag
        )
        try await streamChannel.sendLengthPrefixedCiphertext(confirmCiphertext)

        let finalResponse = try await HandshakeFinalResponse.read(from: streamChannel)
        try verifyServerReadyResponse(
            finalResponse,
            expectedTag: mode.readyTag,
            versionPrefix: mode.readyPrefix,
            session: &session
        )
        return session
    }

    private func checkOlderHostQuickPowerSupport(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey,
        deadline: ContinuousClock.Instant
    ) async throws(NetworkAdapterError) {
        let remaining = deadline - ContinuousClock.now
        guard remaining > .zero else {
            return
        }
        let request = HandshakeRequest(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            pattern: .ik,
            preSharedKey: nil,
            clientPayload: HandshakeWireMode.probe.sealedKind,
            onProvisionalSAS: nil,
            keepSessionOpen: false,
            makeWireHeader: { message1 in
                .probe(noiseMessage1: message1)
            }
        )
        let probeClient = ClientQuicTransport(clientStaticKey: clientStaticKey)
        do throws(NetworkAdapterError) {
            _ = try await probeClient.performHandshake(request, deadline: deadline)
        } catch let .protocolViolation(.unsupportedProtocolVersion(version)) {
            throw .protocolViolation(.unsupportedProtocolVersion(version))
        } catch .unauthorizedPeer {
            throw .unauthorizedPeer
        } catch {
            return
        }
        throw .hostDoesNotSupportQuickPower
    }
}
