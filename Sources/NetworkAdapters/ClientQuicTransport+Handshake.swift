import CoreProtocol
import CryptoNoise
import Foundation
import Network

extension ClientQuicTransport {
    func performHandshake(
        _ request: HandshakeRequest,
        deadline: ContinuousClock.Instant? = nil
    ) async throws(NetworkAdapterError) -> String {
        await close()
        let lifetime = CompositeSocketLifetime()
        if let deadline {
            return try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
                try await self.executeHandshake(request, lifetime: lifetime, deadline: deadline)
            }
        }
        do {
            return try await withTaskCancellationHandler {
                try await executeHandshake(request, lifetime: lifetime, deadline: nil)
            } onCancel: {
                lifetime.abort()
            }
        } catch let error as NetworkAdapterError {
            throw error
        } catch {
            throw .connectionClosed
        }
    }

    func openReadyStreamChannel(
        to endpoint: NWEndpoint,
        lifetime: CompositeSocketLifetime,
        connectTimeoutSeconds: TimeInterval? = 5.0
    ) async throws(NetworkAdapterError) -> QuicStreamChannel {
        let parameters = makeClientQuicParameters(
            to: endpoint,
            queue: queue,
            idleTimeoutSeconds: idleTimeoutSeconds
        )
        let connection = NWConnection(to: endpoint, using: parameters)
        let targetQueue = queue
        pendingConnection = connection
        lifetime.register(abort: { connection.cancel() })
        do throws(NetworkAdapterError) {
            if let connectTimeoutSeconds {
                let connectLifetime = CompositeSocketLifetime()
                connectLifetime.register(abort: { connection.cancel() })
                try await withSocketDeadline(
                    deadlineFromNow(seconds: connectTimeoutSeconds),
                    lifetime: connectLifetime
                ) {
                    try await waitUntilConnectionReady(connection, queue: targetQueue)
                }
            } else {
                try await waitUntilConnectionReady(connection, queue: targetQueue)
            }
        } catch {
            if pendingConnection === connection {
                pendingConnection = nil
            }
            connection.cancel()
            throw error
        }
        guard !Task.isCancelled, !lifetime.isAborted, pendingConnection === connection else {
            if pendingConnection === connection {
                pendingConnection = nil
            }
            connection.cancel()
            throw .connectionClosed
        }
        pendingConnection = nil
        let streamChannel = QuicStreamChannel(connection: connection)
        lifetime.register(
            abort: { connection.cancel() },
            waitForClosure: { await streamChannel.close() }
        )
        return streamChannel
    }

    private func executeHandshake(
        _ request: HandshakeRequest,
        lifetime: CompositeSocketLifetime,
        deadline: ContinuousClock.Instant?
    ) async throws(NetworkAdapterError) -> String {
        let streamChannel = try await openReadyStreamChannel(
            to: request.endpoint,
            lifetime: lifetime,
            connectTimeoutSeconds: deadline == nil ? 5.0 : nil
        )
        handshakeChannel = streamChannel

        do throws(NetworkAdapterError) {
            var session = try await completeNoiseExchange(
                request,
                on: streamChannel,
                lifetime: lifetime,
                deadline: deadline
            )
            let confirmCiphertext = try encryptHandshakeMessage(&session, plaintext: HandshakeConfirmation.clientTag)
            try await streamChannel.sendLengthPrefixedCiphertext(confirmCiphertext)

            let finalResponse = request.onProvisionalSAS == nil
                ? try await readAnswer(before: deadline, lifetime: lifetime) {
                    try await HandshakeFinalResponse.read(from: streamChannel)
                }
                : try await waitForTheOwner(on: streamChannel, wait: request.approvalWait, lifetime: lifetime)
            try verifyServerReadyResponse(finalResponse, session: &session)
            handshakeChannel = nil
            guard !Task.isCancelled, !lifetime.isAborted else {
                await streamChannel.close()
                throw .connectionClosed
            }
            if request.keepSessionOpen {
                installActiveSession(channel: streamChannel, transport: session)
            } else {
                await streamChannel.close()
            }
            return session.shortAuthenticationString
        } catch {
            if handshakeChannel === streamChannel {
                handshakeChannel = nil
            }
            await streamChannel.close()
            throw error
        }
    }

    private func waitForTheOwner(
        on streamChannel: QuicStreamChannel,
        wait: PairingApprovalWait,
        lifetime: CompositeSocketLifetime
    ) async throws(NetworkAdapterError) -> HandshakeFinalResponse {
        await streamChannel.setKeepAlive(.seconds(Int(wait.pingSeconds)))
        let response = try await withSocketDeadline(deadlineFromNow(seconds: wait.seconds), lifetime: lifetime) {
            try await HandshakeFinalResponse.read(from: streamChannel)
        }
        await streamChannel.setKeepAlive(.off)
        return response
    }

    func verifyServerReadyResponse(
        _ finalResponse: HandshakeFinalResponse,
        expectedTag: Data = HandshakeConfirmation.serverReadyTag,
        versionPrefix: String = HandshakeConfirmation.serverReadyPrefix,
        session: inout TransportSession
    ) throws(NetworkAdapterError) {
        switch finalResponse {
        case let .rejected(code):
            throw NetworkAdapterError.fromUnverifiedQuicRejectionCode(code)
        case let .authenticatedRejection(encryptedCode):
            let code = try decodeServerAuthenticatedRejection(encryptedCode, transport: &session)
            throw NetworkAdapterError.from(rejectionCode: code)
        case let .ready(encryptedAck):
            let ackPlaintext = try decryptHandshakeMessage(&session, ciphertext: encryptedAck)
            try HandshakeConfirmation.verifyServerTag(
                ackPlaintext,
                expected: expectedTag,
                versionPrefix: versionPrefix
            )
        }
    }

    private func readAnswer<Answer: Sendable>(
        before deadline: ContinuousClock.Instant?,
        lifetime: CompositeSocketLifetime,
        read: @escaping @Sendable () async throws -> Answer
    ) async throws(NetworkAdapterError) -> Answer {
        try await withSocketDeadline(
            deadline ?? deadlineFromNow(seconds: answerTimeoutSeconds),
            lifetime: lifetime,
            operation: read
        )
    }

    private func completeNoiseExchange(
        _ request: HandshakeRequest,
        on streamChannel: QuicStreamChannel,
        lifetime: CompositeSocketLifetime,
        deadline: ContinuousClock.Instant?
    ) async throws(NetworkAdapterError) -> TransportSession {
        var initiator = try makeInitiator(
            pattern: request.pattern,
            hostPublicKey: request.hostPublicKey,
            preSharedKey: request.preSharedKey
        )
        let message1 = try writeInitiatorMessage1(&initiator, payload: request.clientPayload)
        let wireHeader = try request.makeWireHeader(message1).encode()
        try await streamChannel.sendRaw(wireHeader)

        let response = try await readAnswer(before: deadline, lifetime: lifetime) {
            try await HandshakeServerResponse.read(from: streamChannel)
        }
        let session: TransportSession
        switch response {
        case let .rejected(code):
            throw NetworkAdapterError.fromUnverifiedQuicRejectionCode(code)
        case let .accepted(message2):
            session = try finishInitiatorHandshake(&initiator, message2: message2)
        }
        if let onProvisionalSAS = request.onProvisionalSAS {
            await onProvisionalSAS(session.shortAuthenticationString)
        }
        return session
    }

    func encryptHandshakeMessage(
        _ session: inout TransportSession,
        plaintext: Data
    ) throws(NetworkAdapterError) -> Data {
        do {
            return try session.encrypt(plaintext)
        } catch {
            throw .noise(error)
        }
    }

    func decryptHandshakeMessage(
        _ session: inout TransportSession,
        ciphertext: Data
    ) throws(NetworkAdapterError) -> Data {
        do {
            return try session.decrypt(ciphertext)
        } catch {
            throw .noise(error)
        }
    }

    func makeInitiator(
        pattern: NoisePattern,
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey?
    ) throws(NetworkAdapterError) -> HandshakeState {
        do {
            return try HandshakeState(
                pattern: pattern,
                role: .initiator,
                localStatic: clientStaticKey,
                remoteStatic: hostPublicKey,
                prologue: HostQuicConfiguration.protocolPrologue,
                preSharedKey: preSharedKey
            )
        } catch {
            throw .noise(error)
        }
    }

    func writeInitiatorMessage1(
        _ initiator: inout HandshakeState,
        payload: Data
    ) throws(NetworkAdapterError) -> Data {
        do {
            return try initiator.writeMessage(payload: payload)
        } catch {
            throw .noise(error)
        }
    }

    func finishInitiatorHandshake(
        _ initiator: inout HandshakeState,
        message2: Data
    ) throws(NetworkAdapterError) -> TransportSession {
        do {
            _ = try initiator.readMessage(message2)
            return try initiator.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        } catch {
            throw .noise(error)
        }
    }
}

private extension QuicStreamChannel {
    func setKeepAlive(_ behavior: NWProtocolQUIC.Metadata.KeepAliveBehavior) {
        let metadata = connection.metadata(definition: NWProtocolQUIC.definition) as? NWProtocolQUIC.Metadata
        metadata?.keepAlive = behavior
    }
}
