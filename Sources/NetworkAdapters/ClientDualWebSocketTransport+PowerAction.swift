import CoreProtocol
import CryptoNoise
import Foundation

extension ClientDualWebSocketTransport {
    private struct ShortRequestContext {
        let request: ShortRequest
        let endpoint: DualWebSocketEndpoint
        let hostPublicKey: NoisePublicKey
        let session: URLSession
        let delegate: DualWebSocketSessionDelegate
        let deadline: ContinuousClock.Instant
        let timeoutSeconds: TimeInterval
        let lifetime: CompositeSocketLifetime
        let submission: PowerActionSubmissionFlag
        let canSendFrame: @Sendable () async -> Bool
    }

    private struct OpenShortRequest {
        let socket: URLSessionWebSocketTask
        let transport: TransportSession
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

    func sendShortRequest(
        _ request: ShortRequest,
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval,
        replySeconds: TimeInterval? = nil,
        canSendFrame: @escaping @Sendable () async -> Bool = { true }
    ) async throws(NetworkAdapterError) -> ControlMessage {
        try await requirePowerPermission(canSendFrame)
        let clampedTimeout = max(0.05, timeoutSeconds)
        let replyTimeout = max(0.05, replySeconds ?? timeoutSeconds)
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let session = makeURLSession(
            delegate: sessionDelegate,
            timeoutSeconds: clampedTimeout + replyTimeout,
            isLoopback: endpoint.isLoopback
        )
        let deadline = deadlineFromNow(seconds: clampedTimeout)
        let lifetime = CompositeSocketLifetime()
        let submission = PowerActionSubmissionFlag()
        lifetime.register(abort: { session.invalidateAndCancel() })
        defer { session.invalidateAndCancel() }

        let context = ShortRequestContext(
            request: request,
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            session: session,
            delegate: sessionDelegate,
            deadline: deadline,
            timeoutSeconds: clampedTimeout + replyTimeout,
            lifetime: lifetime,
            submission: submission,
            canSendFrame: canSendFrame
        )

        do throws(NetworkAdapterError) {
            let open = try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
                try await self.openShortRequest(context)
            }
            let replyDeadline = deadlineFromNow(seconds: replyTimeout)
            return try await withSocketDeadline(replyDeadline, lifetime: lifetime) { [self] in
                try await self.finishShortRequest(context, on: open, until: replyDeadline)
            }
        } catch {
            let resolved = sessionDelegate.recordedFailure(fallback: error)
            if submission.isSubmitted {
                throw .powerActionReplyUncertain("\(resolved)")
            }
            if error == .noise(.authenticationFailed) {
                try await requirePowerPermission(canSendFrame)
                try await verifyOlderHostQuickPowerSupport(
                    endpoint: endpoint,
                    hostPublicKey: hostPublicKey,
                    timeoutSeconds: clampedTimeout,
                    deadline: deadline
                )
                try await requirePowerPermission(canSendFrame)
            }
            throw resolved
        }
    }

    private func openShortRequest(
        _ context: ShortRequestContext
    ) async throws(NetworkAdapterError) -> OpenShortRequest {
        let controlWS = try openWebSocketTask(
            session: context.session,
            endpoint: context.endpoint,
            path: HostDualWebSocketServer.controlPath,
            timeoutSeconds: context.timeoutSeconds
        )
        context.lifetime.register(abort: { (controlWS as URLSessionTask).cancel() })
        return try await OpenShortRequest(
            socket: controlWS,
            transport: completeShortHandshake(on: controlWS, context: context)
        )
    }

    private func finishShortRequest(
        _ context: ShortRequestContext,
        on open: OpenShortRequest,
        until deadline: ContinuousClock.Instant
    ) async throws(NetworkAdapterError) -> ControlMessage {
        defer { (open.socket as URLSessionTask).cancel() }
        var transport = open.transport
        let requestCiphertext = try Self.sealed(context.request.message.controlFrameBytes(), with: &transport)
        try await requirePowerPermission(context.canSendFrame)
        context.submission.markSubmitted()
        try await sendBinary(requestCiphertext, on: open.socket, delegate: context.delegate, deadline: deadline)

        let replyCiphertext = try await receiveBinary(on: open.socket, delegate: context.delegate, deadline: deadline)
        guard replyCiphertext.count <= HostSessionArbiter.maxPowerActionCiphertextBytes else {
            throw .messageTooLarge(
                maxBytes: HostSessionArbiter.maxPowerActionCiphertextBytes,
                actual: replyCiphertext.count
            )
        }
        return try ControlMessage(controlFrameBytes: Self.opened(replyCiphertext, with: &transport))
    }

    private func completeShortHandshake(
        on controlWS: URLSessionWebSocketTask,
        context: ShortRequestContext
    ) async throws(NetworkAdapterError) -> TransportSession {
        var handshake = try makeClientHandshakeState(
            pattern: .ik,
            hostPublicKey: context.hostPublicKey,
            preSharedKey: nil
        )
        let mode = context.request.mode
        let message1: Data
        do {
            message1 = try handshake.writeMessage(payload: mode.wireMode.sealedKind)
        } catch {
            throw .noise(error)
        }
        let clientWire = try mode.wireHeader(noiseMessage1: message1).encode()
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
            clientTag: mode.clientTag,
            expectedServerTag: mode.readyTag,
            versionPrefix: mode.readyPrefix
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

    private static func sealed(
        _ plaintext: Data,
        with transport: inout TransportSession
    ) throws(NetworkAdapterError) -> Data {
        do {
            return try transport.encrypt(plaintext)
        } catch {
            throw .noise(error)
        }
    }

    private static func opened(
        _ ciphertext: Data,
        with transport: inout TransportSession
    ) throws(NetworkAdapterError) -> Data {
        do {
            return try transport.decrypt(ciphertext)
        } catch {
            throw .noise(error)
        }
    }
}
