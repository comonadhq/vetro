import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

extension ClientDualWebSocketTransport {
    func runControlHandshake(
        on wsTask: URLSessionWebSocketTask,
        request: EstablishedHandshakeRequest
    ) async throws(NetworkAdapterError) -> FinalizedDualWebSocketSession {
        let pattern: NoisePattern
        let psk: NoisePreSharedKey?
        let clientPayload: Data
        let provisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
        switch request.mode {
        case let .pairing(_, preSharedKey, clientName, approval):
            pattern = .ikPSK2
            psk = preSharedKey
            clientPayload = Data(clientName.utf8)
            provisionalSAS = approval?.showCode
        case .reconnect:
            pattern = .ik
            psk = nil
            clientPayload = HandshakeWireMode.reconnect.sealedKind
            provisionalSAS = nil
        }
        var handshake = try makeClientHandshakeState(
            pattern: pattern,
            hostPublicKey: request.hostPublicKey,
            preSharedKey: psk
        )
        let message1: Data
        do {
            message1 = try handshake.writeMessage(payload: clientPayload)
        } catch {
            throw .noise(error)
        }
        let wire: Data = switch request.mode {
        case let .pairing(ticketID, _, _, _):
            try HandshakeClientMessage.pairing(ticketID: ticketID, noiseMessage1: message1).encode()
        case .reconnect:
            try HandshakeClientMessage.reconnect(noiseMessage1: message1).encode()
        }
        try await sendBinary(wire, on: wsTask, delegate: request.delegate, deadline: request.deadlines.handshake)
        let respBytes = try await receiveBinary(
            on: wsTask,
            delegate: request.delegate,
            deadline: request.deadlines.handshake
        )
        let serverResponse = try HandshakeServerResponse.decode(respBytes)
        let message2 = try extractAcceptedMessage2(serverResponse)
        var finalized = try completeInitiatorHandshake(handshake: &handshake, message2: message2)
        if let provisionalSAS {
            try ensureHandshakeCurrent(request.generation)
            setPendingHandshakeInProvisionalSAS(true, generation: request.generation)
            await provisionalSAS(finalized.controlSession.shortAuthenticationString)
            setPendingHandshakeInProvisionalSAS(false, generation: request.generation)
            try ensureHandshakeCurrent(request.generation)
        }
        try await completeControlConfirmation(
            on: wsTask,
            transport: &finalized.controlSession,
            delegate: request.delegate,
            deadline: request.deadlines.handshake,
            approvalWait: request.mode.approvalWait
        )
        return finalized
    }

    func completeControlConfirmation(
        on wsTask: URLSessionWebSocketTask,
        transport: inout TransportSession,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        deadline: ContinuousClock.Instant,
        approvalWait: PairingApprovalWait? = nil,
        clientTag: Data = HandshakeConfirmation.clientTag,
        expectedServerTag: Data = HandshakeConfirmation.serverReadyTag,
        versionPrefix: String = HandshakeConfirmation.serverReadyPrefix
    ) async throws(NetworkAdapterError) {
        let confirmCiphertext: Data
        do {
            confirmCiphertext = try transport.encrypt(clientTag)
        } catch {
            throw .noise(error)
        }
        try await sendBinary(confirmCiphertext, on: wsTask, delegate: sessionDelegate, deadline: deadline)
        let pings = approvalWait.map { sendPings(on: wsTask, everySeconds: $0.pingSeconds) }
        defer { pings?.cancel() }
        let finalBytes = try await receiveBinary(
            on: wsTask,
            delegate: sessionDelegate,
            deadline: approvalWait.map { deadlineFromNow(seconds: $0.seconds) } ?? deadline
        )
        let finalResponse = try HandshakeFinalResponse.decode(finalBytes)
        switch finalResponse {
        case let .rejected(code):
            throw NetworkAdapterError.fromUnverifiedRejectionCode(code)
        case let .authenticatedRejection(encryptedCode):
            let code = try decodeServerAuthenticatedRejection(encryptedCode, transport: &transport)
            throw NetworkAdapterError.from(rejectionCode: code)
        case let .ready(encryptedAck):
            let ackPlaintext: Data
            do {
                ackPlaintext = try transport.decrypt(encryptedAck)
            } catch {
                throw .noise(error)
            }
            try HandshakeConfirmation.verifyServerTag(
                ackPlaintext,
                expected: expectedServerTag,
                versionPrefix: versionPrefix
            )
        }
    }

    private func sendPings(
        on wsTask: URLSessionWebSocketTask,
        everySeconds seconds: TimeInterval
    ) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled {
                    wsTask.sendPing { _ in }
                }
            }
        }
    }

    func bindMediaLane(
        subsession initialSubsession: DualWebSocketSubsession,
        mode: DualWebSocketMediaBindMode,
        on mediaWS: URLSessionWebSocketTask,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        deadline: ContinuousClock.Instant
    ) async throws(NetworkAdapterError) -> TransportSession {
        var subsession = initialSubsession
        var proofPlaintext = mode == .session ? HandshakeConfirmation.mediaBindTag : HandshakeConfirmation.mediaProbeTag
        proofPlaintext.append(subsession.bindingToken)
        let encryptedProof: Data
        do {
            encryptedProof = try subsession.mediaSession.encrypt(proofPlaintext, associatedData: subsession.bindID)
        } catch {
            throw .noise(error)
        }
        let bindWire = try DualWebSocketMediaBindMessage(
            mode: mode,
            bindID: subsession.bindID,
            encryptedProof: encryptedProof
        ).encode()
        do throws(NetworkAdapterError) {
            try await sendBinary(bindWire, on: mediaWS, delegate: sessionDelegate, deadline: deadline)
            let ackBytes = try await receiveBinary(
                on: mediaWS,
                delegate: sessionDelegate,
                deadline: deadline
            )
            let ack = try HandshakeFinalResponse.decode(ackBytes)
            try verifyMediaBindAck(ack, mode: mode, subsession: &subsession)
        } catch {
            switch error {
            case .cloudflareAccessUnauthorized, .cloudflareAccessForbidden, .quickTunnelDisabled,
                 .quickTunnelExpired, .dualWebSocketMediaBindFailed, .requestTimedOut,
                 .unauthorizedPeer, .hostBusy, .protocolViolation(.unsupportedProtocolVersion):
                throw error
            default:
                throw .dualWebSocketMediaBindFailed("\(error)")
            }
        }
        return subsession.mediaSession
    }

    func openAndBindMediaLane(
        _ request: MediaLaneHandshakeRequest
    ) async throws(NetworkAdapterError) -> (URLSessionWebSocketTask, TransportSession) {
        try ensureHandshakeCurrent(request.generation)
        if let terminal = await request.prefetch.cachedAuthenticatedTermination() {
            throw terminal
        }
        try ensureHandshakeCurrent(request.generation)
        let remaining = request.handshakeDeadline - ContinuousClock.now
        guard remaining > .zero else {
            if let terminal = await awaitAuthenticatedControlTermination(
                from: request.prefetch,
                overallDeadline: request.overallDeadline
            ) {
                throw terminal
            }
            throw .requestTimedOut
        }
        let remainingSeconds = max(
            0.05,
            Double(remaining.components.seconds)
                + Double(remaining.components.attoseconds) / 1_000_000_000_000_000_000.0
        )
        let mediaWS = try await openMediaWebSocketTask(request, remainingSeconds: remainingSeconds)
        await request.prefetch.registerTerminationCallback {
            mediaWS.cancel(with: .normalClosure, reason: nil)
        }
        do throws(NetworkAdapterError) {
            let boundMedia = try await bindMediaLane(
                subsession: request.finalized.mediaSubsession,
                mode: .session,
                on: mediaWS,
                delegate: request.delegate,
                deadline: request.handshakeDeadline
            )
            await request.prefetch.clearTerminationCallback()
            return (mediaWS, boundMedia)
        } catch {
            await request.prefetch.clearTerminationCallback()
            mediaWS.cancel(with: .normalClosure, reason: nil)
            if error != .unauthorizedPeer, error != .hostBusy,
               let terminal = await awaitAuthenticatedControlTermination(
                   from: request.prefetch,
                   overallDeadline: request.overallDeadline
               ) {
                throw terminal
            }
            throw error
        }
    }

    private func openMediaWebSocketTask(
        _ request: MediaLaneHandshakeRequest,
        remainingSeconds: Double
    ) async throws(NetworkAdapterError) -> URLSessionWebSocketTask {
        do throws(NetworkAdapterError) {
            try ensureHandshakeCurrent(request.generation)
            openedMediaSocketCountForTesting += 1
            let mediaWS = try openWebSocketTask(
                session: request.session,
                endpoint: request.endpoint,
                path: HostDualWebSocketServer.mediaPath,
                timeoutSeconds: max(remainingSeconds + 0.5, 1.0)
            )
            registerPendingHandshakeMediaTask(mediaWS, generation: request.generation)
            return mediaWS
        } catch {
            if let terminal = await awaitAuthenticatedControlTermination(
                from: request.prefetch,
                overallDeadline: request.overallDeadline
            ) {
                throw terminal
            }
            throw error
        }
    }

    private func awaitAuthenticatedControlTermination(
        from prefetch: FirstControlReadBox,
        overallDeadline: ContinuousClock.Instant
    ) async -> NetworkAdapterError? {
        let drainDeadline = min(ContinuousClock.now + .milliseconds(150), overallDeadline)
        return await prefetch.awaitAuthenticatedTermination(until: drainDeadline)
    }

    private func verifyMediaBindAck(
        _ ack: HandshakeFinalResponse,
        mode: DualWebSocketMediaBindMode,
        subsession: inout DualWebSocketSubsession
    ) throws(NetworkAdapterError) {
        switch ack {
        case let .rejected(code):
            throw NetworkAdapterError.fromUnverifiedRejectionCode(code)
        case let .authenticatedRejection(encryptedCode):
            let code = try decodeServerAuthenticatedRejection(encryptedCode, transport: &subsession.mediaSession)
            throw NetworkAdapterError.from(rejectionCode: code)
        case let .ready(encryptedAck):
            let expectedTag = mode == .session
                ? HandshakeConfirmation.mediaReadyTag
                : HandshakeConfirmation.mediaProbeReadyTag
            let versionPrefix = mode == .session
                ? HandshakeConfirmation.mediaReadyPrefix
                : HandshakeConfirmation.mediaProbeReadyPrefix
            let plaintext: Data
            do {
                plaintext = try subsession.mediaSession.decrypt(encryptedAck, associatedData: subsession.bindID)
            } catch {
                throw .noise(error)
            }
            do throws(NetworkAdapterError) {
                try HandshakeConfirmation.verifyServerTag(
                    plaintext,
                    expected: expectedTag,
                    versionPrefix: versionPrefix
                )
            } catch let error where error == .noise(.authenticationFailed) {
                throw .dualWebSocketMediaBindFailed("invalid media lane ready ack")
            }
        }
    }

    func makeClientHandshakeState(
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
                prologue: HostDualWebSocketServer.protocolPrologue,
                preSharedKey: preSharedKey
            )
        } catch {
            throw .noise(error)
        }
    }

    func extractAcceptedMessage2(_ response: HandshakeServerResponse) throws(NetworkAdapterError) -> Data {
        switch response {
        case let .accepted(message2):
            message2
        case let .rejected(code):
            throw NetworkAdapterError.fromUnverifiedRejectionCode(code)
        }
    }

    func completeInitiatorHandshake(
        handshake: inout HandshakeState,
        message2: Data
    ) throws(NetworkAdapterError) -> FinalizedDualWebSocketSession {
        do {
            _ = try handshake.readMessage(message2)
            return try handshake.finalizeDualWebSocket(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        } catch {
            throw .noise(error)
        }
    }

    static func makeURLSessionConfiguration(
        timeoutSeconds: TimeInterval,
        isLoopback: Bool
    ) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = false
        if isLoopback {
            config.connectionProxyDictionary = [:]
        }
        return config
    }

    func makeURLSession(
        delegate: DualWebSocketSessionDelegate,
        timeoutSeconds: TimeInterval,
        isLoopback: Bool = false
    ) -> URLSession {
        let config = Self.makeURLSessionConfiguration(timeoutSeconds: timeoutSeconds, isLoopback: isLoopback)
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    func openWebSocketTask(
        session: URLSession,
        endpoint: DualWebSocketEndpoint,
        path: String,
        timeoutSeconds: TimeInterval
    ) throws(NetworkAdapterError) -> URLSessionWebSocketTask {
        let url = try endpoint.url(forPath: path)
        var request = URLRequest(url: url, timeoutInterval: timeoutSeconds)
        for (header, value) in endpoint.auth.httpHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = WebSocketFrameCodec.defaultMaxFrameBytes
        task.resume()
        return task
    }

    func sendBinary(
        _ data: Data,
        on task: URLSessionWebSocketTask,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) {
        try await sendBinary(
            data,
            on: task,
            delegate: sessionDelegate,
            deadline: deadlineFromNow(seconds: timeoutSeconds)
        )
    }

    func sendBinary(
        _ data: Data,
        on task: URLSessionWebSocketTask,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        deadline: ContinuousClock.Instant
    ) async throws(NetworkAdapterError) {
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { (task as URLSessionTask).cancel() })
        do throws(NetworkAdapterError) {
            try await sendWithSocketDeadline(deadline, lifetime: lifetime) {
                try await task.send(.data(data))
            }
        } catch {
            throw sessionDelegate.mapTransportFailure(for: task, fallback: error)
        }
    }

    func receiveBinary(
        on task: URLSessionWebSocketTask,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        deadline: ContinuousClock.Instant
    ) async throws(NetworkAdapterError) -> Data {
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { (task as URLSessionTask).cancel() })
        do throws(NetworkAdapterError) {
            let message = try await withSocketDeadline(
                deadline,
                lifetime: lifetime
            ) {
                try await task.receive()
            }
            switch message {
            case let .data(data):
                return data
            case .string:
                throw NetworkAdapterError.invalidHandshakeHeader
            @unknown default:
                throw NetworkAdapterError.invalidHandshakeHeader
            }
        } catch {
            throw sessionDelegate.mapTransportFailure(for: task, fallback: error)
        }
    }

    func receiveBinaryUnbounded(
        on task: URLSessionWebSocketTask,
        delegate sessionDelegate: DualWebSocketSessionDelegate
    ) async throws(NetworkAdapterError) -> Data {
        do {
            let message = try await task.receive()
            switch message {
            case let .data(data):
                return data
            case .string:
                throw NetworkAdapterError.invalidHandshakeHeader
            @unknown default:
                throw NetworkAdapterError.invalidHandshakeHeader
            }
        } catch let error as NetworkAdapterError {
            throw sessionDelegate.mapTransportFailure(for: task, fallback: error)
        } catch {
            throw sessionDelegate.mapTransportFailure(for: task, fallback: .connectionClosed)
        }
    }
}
