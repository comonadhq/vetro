import CoreProtocol
import CryptoNoise
import Foundation

extension ClientDualWebSocketTransport {
    private struct PowerActionExecutionContext {
        let action: PowerActionKind
        let requestID: UUID
        let endpoint: DualWebSocketEndpoint
        let hostPublicKey: NoisePublicKey
        let session: URLSession
        let delegate: DualWebSocketSessionDelegate
        let deadline: ContinuousClock.Instant
        let timeoutSeconds: TimeInterval
        let lifetime: CompositeSocketLifetime
        let submission: PowerActionSubmissionFlag
        let canSendPowerFrame: @Sendable () async -> Bool
    }

    private struct OlderHostProbeContext {
        let session: URLSession
        let delegate: DualWebSocketSessionDelegate
        let endpoint: DualWebSocketEndpoint
        let hostPublicKey: NoisePublicKey
        let timeoutSeconds: TimeInterval
        let deadline: ContinuousClock.Instant
        let lifetime: CompositeSocketLifetime
    }

    public func sendPowerAction(
        _ action: PowerActionKind,
        requestID: UUID = UUID(),
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0,
        canSendPowerFrame: @escaping @Sendable () async -> Bool = { true }
    ) async throws(NetworkAdapterError) -> PowerActionResult {
        try await requirePowerPermission(canSendPowerFrame)
        let clampedTimeout = max(0.05, timeoutSeconds)
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let session = makeURLSession(
            delegate: sessionDelegate,
            timeoutSeconds: clampedTimeout,
            isLoopback: endpoint.isLoopback
        )
        let deadline = deadlineFromNow(seconds: clampedTimeout)
        let lifetime = CompositeSocketLifetime()
        let submission = PowerActionSubmissionFlag()
        lifetime.register(abort: { session.invalidateAndCancel() })
        defer { session.invalidateAndCancel() }

        let context = PowerActionExecutionContext(
            action: action,
            requestID: requestID,
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            session: session,
            delegate: sessionDelegate,
            deadline: deadline,
            timeoutSeconds: clampedTimeout,
            lifetime: lifetime,
            submission: submission,
            canSendPowerFrame: canSendPowerFrame
        )

        do throws(NetworkAdapterError) {
            return try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
                try await self.executePowerAction(context)
            }
        } catch {
            let resolved = sessionDelegate.recordedFailure(fallback: error)
            if submission.isSubmitted {
                throw .powerActionReplyUncertain("\(resolved)")
            }
            if error == .noise(.authenticationFailed) {
                try await requirePowerPermission(canSendPowerFrame)
                try await verifyOlderHostQuickPowerSupport(
                    endpoint: endpoint,
                    hostPublicKey: hostPublicKey,
                    timeoutSeconds: clampedTimeout,
                    deadline: deadline
                )
                try await requirePowerPermission(canSendPowerFrame)
            }
            throw resolved
        }
    }

    private func executePowerAction(
        _ context: PowerActionExecutionContext
    ) async throws(NetworkAdapterError) -> PowerActionResult {
        let controlWS = try openWebSocketTask(
            session: context.session,
            endpoint: context.endpoint,
            path: HostDualWebSocketServer.controlPath,
            timeoutSeconds: context.timeoutSeconds
        )
        context.lifetime.register(abort: { (controlWS as URLSessionTask).cancel() })
        defer { (controlWS as URLSessionTask).cancel() }

        var transport = try await completePowerActionHandshake(on: controlWS, context: context)
        let requestCiphertext = try encodePowerActionFrame(
            action: context.action,
            requestID: context.requestID,
            transport: &transport
        )
        try await requirePowerPermission(context.canSendPowerFrame)
        context.submission.markSubmitted()
        try await sendBinary(requestCiphertext, on: controlWS, delegate: context.delegate, deadline: context.deadline)

        let replyCiphertext = try await receiveBinary(
            on: controlWS,
            delegate: context.delegate,
            deadline: context.deadline
        )
        guard replyCiphertext.count <= HostSessionArbiter.maxPowerActionCiphertextBytes else {
            throw .messageTooLarge(
                maxBytes: HostSessionArbiter.maxPowerActionCiphertextBytes,
                actual: replyCiphertext.count
            )
        }
        return try decodePowerActionResult(
            replyCiphertext,
            expectedRequestID: context.requestID,
            expectedAction: context.action,
            transport: &transport
        )
    }

    private func completePowerActionHandshake(
        on controlWS: URLSessionWebSocketTask,
        context: PowerActionExecutionContext
    ) async throws(NetworkAdapterError) -> TransportSession {
        var handshake = try makeClientHandshakeState(
            pattern: .ik,
            hostPublicKey: context.hostPublicKey,
            preSharedKey: nil
        )
        let message1: Data
        do {
            message1 = try handshake.writeMessage(payload: Data())
        } catch {
            throw .noise(error)
        }
        let clientWire = try HandshakeClientMessage.powerAction(noiseMessage1: message1).encode()
        try await sendBinary(clientWire, on: controlWS, delegate: context.delegate, deadline: context.deadline)

        let serverRespBytes = try await receiveBinary(
            on: controlWS,
            delegate: context.delegate,
            deadline: context.deadline
        )
        let serverResponse = try HandshakeServerResponse.decode(serverRespBytes)
        let message2 = try extractAcceptedMessage2(serverResponse)
        var transport: TransportSession
        do {
            _ = try handshake.readMessage(message2)
            transport = try handshake.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        } catch {
            throw .noise(error)
        }

        try await completeControlConfirmation(
            on: controlWS,
            transport: &transport,
            delegate: context.delegate,
            deadline: context.deadline,
            clientTag: HandshakeConfirmation.powerActionClientTag,
            expectedServerTag: HandshakeConfirmation.powerActionReadyTag,
            versionPrefix: HandshakeConfirmation.powerActionReadyPrefix
        )
        return transport
    }

    private func verifyOlderHostQuickPowerSupport(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval,
        deadline: ContinuousClock.Instant
    ) async throws(NetworkAdapterError) {
        guard deadline - ContinuousClock.now > .zero else {
            return
        }
        let probeDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let probeSession = makeURLSession(
            delegate: probeDelegate,
            timeoutSeconds: timeoutSeconds,
            isLoopback: endpoint.isLoopback
        )
        let probeLifetime = CompositeSocketLifetime()
        probeLifetime.register(abort: { probeSession.invalidateAndCancel() })
        defer { probeSession.invalidateAndCancel() }

        let probeContext = OlderHostProbeContext(
            session: probeSession,
            delegate: probeDelegate,
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds,
            deadline: deadline,
            lifetime: probeLifetime
        )
        do throws(NetworkAdapterError) {
            try await withSocketDeadline(deadline, lifetime: probeLifetime) { [self] in
                try await self.executeOlderHostControlProbe(probeContext)
            }
        } catch let .protocolViolation(.unsupportedProtocolVersion(version)) {
            throw .protocolViolation(.unsupportedProtocolVersion(version))
        } catch .unauthorizedPeer {
            throw .unauthorizedPeer
        } catch {
            return
        }
        throw .hostDoesNotSupportQuickPower
    }

    private func executeOlderHostControlProbe(
        _ context: OlderHostProbeContext
    ) async throws(NetworkAdapterError) {
        let controlWS = try openWebSocketTask(
            session: context.session,
            endpoint: context.endpoint,
            path: HostDualWebSocketServer.controlPath,
            timeoutSeconds: context.timeoutSeconds
        )
        context.lifetime.register(abort: { (controlWS as URLSessionTask).cancel() })
        defer { (controlWS as URLSessionTask).cancel() }

        var handshake = try makeClientHandshakeState(
            pattern: .ik,
            hostPublicKey: context.hostPublicKey,
            preSharedKey: nil
        )
        let message1: Data
        do {
            message1 = try handshake.writeMessage(payload: HandshakeWireMode.probe.sealedKind)
        } catch {
            throw .noise(error)
        }
        let wire = try HandshakeClientMessage.probe(noiseMessage1: message1).encode()
        try await sendBinary(wire, on: controlWS, delegate: context.delegate, deadline: context.deadline)
        let respBytes = try await receiveBinary(on: controlWS, delegate: context.delegate, deadline: context.deadline)
        let serverResponse = try HandshakeServerResponse.decode(respBytes)
        let message2 = try extractAcceptedMessage2(serverResponse)
        var finalized = try completeInitiatorHandshake(handshake: &handshake, message2: message2)
        try await completeControlConfirmation(
            on: controlWS,
            transport: &finalized.controlSession,
            delegate: context.delegate,
            deadline: context.deadline
        )
    }

    private func encodePowerActionFrame(
        action: PowerActionKind,
        requestID: UUID,
        transport: inout TransportSession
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
        do {
            return try transport.encrypt(frameBytes)
        } catch {
            throw .noise(error)
        }
    }

    private func decodePowerActionResult(
        _ ciphertext: Data,
        expectedRequestID: UUID,
        expectedAction: PowerActionKind,
        transport: inout TransportSession
    ) throws(NetworkAdapterError) -> PowerActionResult {
        let plaintext: Data
        do {
            plaintext = try transport.decrypt(ciphertext)
        } catch {
            throw .noise(error)
        }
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
