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

extension ClientQuicTransport {
    public func sendPowerAction(
        _ action: PowerActionKind,
        requestID: UUID = UUID(),
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0,
        canSendPowerFrame: @escaping @Sendable () async -> Bool = { true }
    ) async throws(NetworkAdapterError) -> PowerActionResult {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw .connectionFailed("invalid port \(port)")
        }
        return try await sendPowerAction(
            action,
            requestID: requestID,
            endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds,
            canSendPowerFrame: canSendPowerFrame
        )
    }

    public func sendPowerAction(
        _ action: PowerActionKind,
        requestID: UUID = UUID(),
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0,
        canSendPowerFrame: @escaping @Sendable () async -> Bool = { true }
    ) async throws(NetworkAdapterError) -> PowerActionResult {
        let deadline = deadlineFromNow(seconds: max(0.05, timeoutSeconds))
        let lifetime = CompositeSocketLifetime()
        let submission = PowerActionSubmissionFlag()
        let request = ShortPowerActionRequestContext(
            action: action,
            requestID: requestID,
            hostPublicKey: hostPublicKey,
            timeoutSeconds: max(0.05, timeoutSeconds),
            canSendPowerFrame: canSendPowerFrame
        )
        do throws(NetworkAdapterError) {
            return try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
                try await self.executePowerAction(
                    request: request,
                    endpoint: endpoint,
                    lifetime: lifetime,
                    submission: submission
                )
            }
        } catch {
            if submission.isSubmitted {
                throw .powerActionReplyUncertain("\(error)")
            }
            if error == .noise(.authenticationFailed) {
                try await requirePowerPermission(request.canSendPowerFrame)
                try await checkOlderHostQuickPowerSupport(
                    endpoint: endpoint,
                    hostPublicKey: hostPublicKey,
                    deadline: deadline
                )
                try await requirePowerPermission(request.canSendPowerFrame)
                throw .noise(.authenticationFailed)
            }
            throw error
        }
    }

    private func executePowerAction(
        request: ShortPowerActionRequestContext,
        endpoint: NWEndpoint,
        lifetime: CompositeSocketLifetime,
        submission: PowerActionSubmissionFlag
    ) async throws(NetworkAdapterError) -> PowerActionResult {
        try await requirePowerPermission(request.canSendPowerFrame)
        let streamChannel = try await openIsolatedPowerStreamChannel(to: endpoint, lifetime: lifetime)

        do throws(NetworkAdapterError) {
            var session = try await completePowerActionHandshake(
                hostPublicKey: request.hostPublicKey,
                on: streamChannel
            )
            let requestCiphertext = try encodeEncryptedPowerActionRequest(
                action: request.action,
                requestID: request.requestID,
                session: &session
            )
            try await requirePowerPermission(request.canSendPowerFrame)
            submission.markSubmitted()
            try await streamChannel.sendLengthPrefixedCiphertext(requestCiphertext)

            let replyCiphertext = try await streamChannel.readLengthPrefixedCiphertext(
                maxCiphertextBytes: HostSessionArbiter.maxPowerActionCiphertextBytes
            )
            let result = try decodeEncryptedPowerActionResult(
                replyCiphertext,
                expectedRequestID: request.requestID,
                expectedAction: request.action,
                session: &session
            )
            await streamChannel.close()
            return result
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

    private func completePowerActionHandshake(
        hostPublicKey: NoisePublicKey,
        on streamChannel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> TransportSession {
        var initiator = try makeInitiator(pattern: .ik, hostPublicKey: hostPublicKey, preSharedKey: nil)
        let message1 = try writeInitiatorMessage1(&initiator, payload: Data())
        let wireHeader = try HandshakeClientMessage.powerAction(noiseMessage1: message1).encode()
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
            plaintext: HandshakeConfirmation.powerActionClientTag
        )
        try await streamChannel.sendLengthPrefixedCiphertext(confirmCiphertext)

        let finalResponse = try await HandshakeFinalResponse.read(from: streamChannel)
        try verifyServerReadyResponse(
            finalResponse,
            expectedTag: HandshakeConfirmation.powerActionReadyTag,
            versionPrefix: HandshakeConfirmation.powerActionReadyPrefix,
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

    private func encodeEncryptedPowerActionRequest(
        action: PowerActionKind,
        requestID: UUID,
        session: inout TransportSession
    ) throws(NetworkAdapterError) -> Data {
        let frameBytes: Data
        do {
            let control: ControlMessage = switch action {
            case .lock:
                .lockMac(requestID: requestID)
            case .sleep:
                .sleepMac(requestID: requestID)
            }
            let payload = try control.encode()
            frameBytes = try WireFrame(channel: .control, payload: payload).encode()
        } catch {
            throw .protocolViolation(error)
        }
        return try encryptHandshakeMessage(&session, plaintext: frameBytes)
    }

    private func decodeEncryptedPowerActionResult(
        _ ciphertext: Data,
        expectedRequestID: UUID,
        expectedAction: PowerActionKind,
        session: inout TransportSession
    ) throws(NetworkAdapterError) -> PowerActionResult {
        let plaintext = try decryptHandshakeMessage(&session, ciphertext: ciphertext)
        let frame: WireFrame
        let message: ControlMessage
        do throws(ProtocolError) {
            frame = try WireFrame.decode(plaintext)
            guard frame.channel == .control else {
                throw .invalidState(expected: "control", actual: "\(frame.channel)")
            }
            message = try ControlMessage.decode(frame.payload)
        } catch {
            throw .protocolViolation(error)
        }
        guard case let .powerActionResult(result) = message,
              result.requestID == expectedRequestID,
              result.action == expectedAction
        else {
            throw .protocolViolation(.invalidState(expected: "powerActionResult", actual: "otherControl"))
        }
        return result
    }
}
