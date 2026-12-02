import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import TransportCore

extension ClientDualWebSocketTransport {
    func runControlHandshake(
        on wsTask: URLSessionWebSocketTask,
        hostPublicKey: NoisePublicKey,
        mode: ConnectMode,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        deadline: ContinuousClock.Instant
    ) async throws(NetworkAdapterError) -> FinalizedDualWebSocketSession {
        let pattern: NoisePattern
        let psk: NoisePreSharedKey?
        let clientPayload: Data
        let provisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
        switch mode {
        case let .pairing(_, preSharedKey, clientName, onProvisionalSAS):
            pattern = .ikPSK2
            psk = preSharedKey
            clientPayload = Data(clientName.utf8)
            provisionalSAS = onProvisionalSAS
        case .reconnect:
            pattern = .ik
            psk = nil
            clientPayload = Data()
            provisionalSAS = nil
        }
        var handshake = try makeClientHandshakeState(pattern: pattern, hostPublicKey: hostPublicKey, preSharedKey: psk)
        let message1: Data
        do {
            message1 = try handshake.writeMessage(payload: clientPayload)
        } catch {
            throw .noise(error)
        }
        let wire: Data = switch mode {
        case let .pairing(ticketID, _, _, _):
            try HandshakeClientMessage.pairing(ticketID: ticketID, noiseMessage1: message1).encode()
        case .reconnect:
            try HandshakeClientMessage.reconnect(noiseMessage1: message1).encode()
        }
        try await sendBinary(wire, on: wsTask, delegate: sessionDelegate, deadline: deadline)
        let respBytes = try await receiveBinary(on: wsTask, delegate: sessionDelegate, deadline: deadline)
        let serverResponse = try HandshakeServerResponse.decode(respBytes)
        let message2 = try extractAcceptedMessage2(serverResponse)
        var finalized = try completeInitiatorHandshake(handshake: &handshake, message2: message2)
        if let provisionalSAS {
            await provisionalSAS(finalized.controlSession.shortAuthenticationString)
        }
        try await completeControlConfirmation(
            on: wsTask,
            transport: &finalized.controlSession,
            delegate: sessionDelegate,
            deadline: deadline
        )
        return finalized
    }

    func completeControlConfirmation(
        on wsTask: URLSessionWebSocketTask,
        transport: inout TransportSession,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        deadline: ContinuousClock.Instant
    ) async throws(NetworkAdapterError) {
        let confirmCiphertext: Data
        do {
            confirmCiphertext = try transport.encrypt(HandshakeConfirmation.clientTag)
        } catch {
            throw .noise(error)
        }
        try await sendBinary(confirmCiphertext, on: wsTask, delegate: sessionDelegate, deadline: deadline)
        let finalBytes = try await receiveBinary(on: wsTask, delegate: sessionDelegate, deadline: deadline)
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
            guard ackPlaintext == HandshakeConfirmation.serverReadyTag else {
                throw .noise(.authenticationFailed)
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
                 .unauthorizedPeer, .hostBusy:
                throw error
            default:
                throw .dualWebSocketMediaBindFailed("\(error)")
            }
        }
        return subsession.mediaSession
    }

    func openAndBindMediaLane(
        endpoint: DualWebSocketEndpoint,
        session: URLSession,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        control: (task: URLSessionWebSocketTask, finalized: FinalizedDualWebSocketSession),
        deadlines: (handshake: ContinuousClock.Instant, overall: ContinuousClock.Instant)
    ) async throws(NetworkAdapterError) -> (URLSessionWebSocketTask, TransportSession) {
        let remaining = deadlines.handshake - ContinuousClock.now
        guard remaining > .zero else {
            if let terminal = await inspectControlLaneForAuthenticatedTermination(
                on: control.task,
                controlSession: control.finalized.controlSession,
                delegate: sessionDelegate,
                overallDeadline: deadlines.overall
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
        let mediaWS: URLSessionWebSocketTask
        do throws(NetworkAdapterError) {
            mediaWS = try openWebSocketTask(
                session: session,
                endpoint: endpoint,
                path: HostDualWebSocketServer.mediaPath,
                timeoutSeconds: max(remainingSeconds + 0.5, 1.0)
            )
        } catch {
            if let terminal = await inspectControlLaneForAuthenticatedTermination(
                on: control.task,
                controlSession: control.finalized.controlSession,
                delegate: sessionDelegate,
                overallDeadline: deadlines.overall
            ) {
                throw terminal
            }
            throw error
        }
        do throws(NetworkAdapterError) {
            let boundMedia = try await bindMediaLane(
                subsession: control.finalized.mediaSubsession,
                mode: .session,
                on: mediaWS,
                delegate: sessionDelegate,
                deadline: deadlines.handshake
            )
            return (mediaWS, boundMedia)
        } catch {
            mediaWS.cancel(with: .normalClosure, reason: nil)
            if error != .unauthorizedPeer, error != .hostBusy,
               let terminal = await inspectControlLaneForAuthenticatedTermination(
                   on: control.task,
                   controlSession: control.finalized.controlSession,
                   delegate: sessionDelegate,
                   overallDeadline: deadlines.overall
               ) {
                throw terminal
            }
            throw error
        }
    }

    private func inspectControlLaneForAuthenticatedTermination(
        on controlWS: URLSessionWebSocketTask,
        controlSession: TransportSession,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        overallDeadline: ContinuousClock.Instant
    ) async -> NetworkAdapterError? {
        guard !Task.isCancelled else {
            return nil
        }
        let now = ContinuousClock.now
        let drainDeadline = max(min(now + .milliseconds(150), overallDeadline), now + .milliseconds(10))
        guard let ciphertext = try? await receiveBinary(
            on: controlWS,
            delegate: sessionDelegate,
            deadline: drainDeadline
        ) else {
            return nil
        }
        if let response = try? HandshakeFinalResponse.decode(ciphertext),
           case let .authenticatedRejection(encryptedCode) = response {
            var session = controlSession
            if let code = try? decodeServerAuthenticatedRejection(encryptedCode, transport: &session) {
                return NetworkAdapterError.from(rejectionCode: code)
            }
        }
        var session = controlSession
        if let plaintext = try? session.decrypt(ciphertext),
           let frame = try? WireFrame.decode(plaintext),
           frame.channel == .control,
           let message = try? ControlMessage.decode(frame.payload),
           case .revokeSession = message {
            return .unauthorizedPeer
        }
        return nil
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
            let plaintext: Data
            do {
                plaintext = try subsession.mediaSession.decrypt(encryptedAck, associatedData: subsession.bindID)
            } catch {
                throw .noise(error)
            }
            guard plaintext == expectedTag else {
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
                prologue: HostQuicConfiguration.protocolPrologue,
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

    func makeURLSession(delegate: DualWebSocketSessionDelegate, timeoutSeconds: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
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
        lifetime.register(abort: { task.cancel(with: .goingAway, reason: nil) })
        do throws(NetworkAdapterError) {
            try await withSocketDeadline(
                deadline,
                lifetime: lifetime
            ) {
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
        lifetime.register(abort: { task.cancel(with: .goingAway, reason: nil) })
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

final class DualWebSocketSessionDelegate: NSObject, URLSessionWebSocketDelegate, URLSessionTaskDelegate,
    Sendable {
    private let isQuickTunnel: Bool
    private let statusByTaskID = Mutex<[Int: Int]>([:])

    init(isQuickTunnel: Bool) {
        self.isQuickTunnel = isQuickTunnel
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        statusByTaskID.withLock { $0[task.taskIdentifier] = response.statusCode }
        completionHandler(nil)
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError _: (any Error)?) {
        if let http = task.response as? HTTPURLResponse {
            statusByTaskID.withLock { current in
                if current[task.taskIdentifier] == nil {
                    current[task.taskIdentifier] = http.statusCode
                }
            }
        }
    }

    func mapTransportFailure(for task: URLSessionTask, fallback: NetworkAdapterError) -> NetworkAdapterError {
        let recorded = statusByTaskID.withLock { $0[task.taskIdentifier] }
        let status = recorded ?? (task.response as? HTTPURLResponse)?.statusCode
        guard let status else {
            return fallback
        }
        switch status {
        case 301, 302, 303, 307, 308:
            return .cloudflareAccessUnauthorized("Cloudflare Access web sign-in required")
        case 401:
            return .cloudflareAccessUnauthorized("Cloudflare Access rejected missing or expired credentials")
        case 403:
            return .cloudflareAccessForbidden("Cloudflare Access policy denied access")
        case 503:
            return isQuickTunnel ? .quickTunnelExpired : .connectionFailed("Host Dual-WSS returned HTTP 503")
        default:
            return fallback
        }
    }
}
