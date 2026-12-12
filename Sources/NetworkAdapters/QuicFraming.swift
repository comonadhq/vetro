import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization

private final class DisconnectTracker: Sendable {
    private let state = Mutex<(disconnected: Bool, handler: (@Sendable () -> Void)?)>((false, nil))

    func markDisconnected() {
        let callback: (@Sendable () -> Void)? = state.withLock { current in
            current.disconnected = true
            let pending = current.handler
            current.handler = nil
            return pending
        }
        callback?()
    }

    func setHandler(_ handler: (@Sendable () -> Void)?, isClosed: Bool) {
        let shouldInvokeImmediately: Bool = state.withLock { current in
            guard let handler else {
                current.handler = nil
                return false
            }
            if current.disconnected || isClosed {
                current.handler = nil
                return true
            }
            current.handler = handler
            return false
        }
        if shouldInvokeImmediately {
            handler?()
        }
    }
}

public actor QuicStreamChannel {
    public static let maxPlaintextFrameBytes = ChannelKind.video.maxPayloadBytes + WireFrame.headerByteCount
    public static let maxCiphertextFrameBytes = maxPlaintextFrameBytes + CipherState.tagByteCount

    private let connection: NWConnection
    private let disconnectTracker = DisconnectTracker()
    private var readBuffer = Data()
    private var isClosed = false

    public init(connection: NWConnection) {
        self.connection = connection
        let tracker = disconnectTracker
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled:
                tracker.markDisconnected()
            case .setup, .waiting, .preparing, .ready:
                break
            @unknown default:
                break
            }
        }
    }

    public func setDisconnectHandler(_ handler: (@Sendable () -> Void)?) {
        disconnectTracker.setHandler(handler, isClosed: isClosed)
    }

    public func readClientHandshake() async throws(NetworkAdapterError) -> HandshakeClientMessage {
        let modeBytes = try await readExact(count: 1)
        guard let rawMode = modeBytes.first, let mode = HandshakeWireMode(rawValue: rawMode) else {
            throw .invalidHandshakeHeader
        }
        switch mode {
        case .pairing:
            let ticketID = try await readExact(count: PairingTicket.ticketIDByteCount)
            let lengthBytes = try await readExact(count: 2)
            let messageLength = decodeBigEndianUInt16(lengthBytes)
            guard messageLength <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: messageLength)
            }
            let message1 = try await readExact(count: messageLength)
            return .pairing(ticketID: ticketID, noiseMessage1: message1)
        case .reconnect:
            let lengthBytes = try await readExact(count: 2)
            let messageLength = decodeBigEndianUInt16(lengthBytes)
            guard messageLength <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: messageLength)
            }
            let message1 = try await readExact(count: messageLength)
            return .reconnect(noiseMessage1: message1)
        case .probe:
            let lengthBytes = try await readExact(count: 2)
            let messageLength = decodeBigEndianUInt16(lengthBytes)
            guard messageLength <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: messageLength)
            }
            let message1 = try await readExact(count: messageLength)
            return .probe(noiseMessage1: message1)
        }
    }

    public func sendLengthPrefixedCiphertext(_ ciphertext: Data) async throws(NetworkAdapterError) {
        _ = try await sendLengthPrefixedCiphertextIfAuthorized(ciphertext, performAuthorizedSubmit: nil)
    }

    func sendLengthPrefixedCiphertextIfAuthorized(
        _ ciphertext: Data,
        performAuthorizedSubmit: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        let packet = try lengthPrefixedPacket(ciphertext)
        return try await sendRawIfAuthorized(packet, performAuthorizedSubmit: performAuthorizedSubmit)
    }

    private func lengthPrefixedPacket(_ ciphertext: Data) throws(NetworkAdapterError) -> Data {
        guard ciphertext.count <= Self.maxCiphertextFrameBytes else {
            throw .messageTooLarge(maxBytes: Self.maxCiphertextFrameBytes, actual: ciphertext.count)
        }
        var packet = Data(capacity: 4 + ciphertext.count)
        packet.append(contentsOf: bigEndianUInt32(UInt32(ciphertext.count)))
        packet.append(ciphertext)
        return packet
    }

    func closeWithFinalFrame(_ ciphertext: Data) async {
        guard isClosed == false else { return }
        guard let packet = try? lengthPrefixedPacket(ciphertext) else { return close() }
        isClosed = true
        disconnectTracker.markDisconnected()
        connection.closeAfterFinalPayload(packet)
    }

    public func readLengthPrefixedCiphertext() async throws(NetworkAdapterError) -> Data {
        let header = try await readExact(count: 4)
        let length = decodeBigEndianUInt32(header)
        guard length > 0, length <= Self.maxCiphertextFrameBytes else {
            throw .messageTooLarge(maxBytes: Self.maxCiphertextFrameBytes, actual: length)
        }
        return try await readExact(count: length)
    }

    public func sendRaw(_ data: Data) async throws(NetworkAdapterError) {
        _ = try await sendRawIfAuthorized(data, performAuthorizedSubmit: nil)
    }

    func sendRawIfAuthorized(
        _ data: Data,
        performAuthorizedSubmit: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        guard !isClosed else {
            throw .connectionClosed
        }
        let connection = connection
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
                    let resumed = Mutex(false)
                    let submit = {
                        connection.send(content: data, completion: .contentProcessed { error in
                            let shouldResume = resumed.withLock { already in
                                guard !already else { return false }
                                already = true
                                return true
                            }
                            guard shouldResume else { return }
                            if let error {
                                continuation.resume(
                                    throwing: NetworkAdapterError.connectionFailed(error.localizedDescription)
                                )
                            } else {
                                continuation.resume(returning: true)
                            }
                        })
                    }
                    let submitted = performAuthorizedSubmit?(submit) ?? {
                        submit()
                        return true
                    }()
                    if !submitted {
                        continuation.resume(returning: false)
                    }
                }
            } onCancel: {
                connection.cancel()
            }
        } catch let adapterError as NetworkAdapterError {
            throw adapterError
        } catch {
            throw .connectionFailed(error.localizedDescription)
        }
    }

    public func readExact(count: Int) async throws(NetworkAdapterError) -> Data {
        guard count >= 0 else {
            throw .invalidHandshakeHeader
        }
        if count == 0 {
            return Data()
        }
        while readBuffer.count < count {
            guard !isClosed else {
                throw .connectionClosed
            }
            let chunk = try await receiveChunk(maxLength: max(4096, count - readBuffer.count))
            if chunk.isEmpty {
                isClosed = true
                throw .connectionClosed
            }
            readBuffer.append(chunk)
        }
        let end = readBuffer.index(readBuffer.startIndex, offsetBy: count)
        let exact = Data(readBuffer[..<end])
        readBuffer = Data(readBuffer[end...])
        return exact
    }

    public func close() {
        isClosed = true
        disconnectTracker.markDisconnected()
        connection.cancel()
    }

    private func receiveChunk(maxLength: Int) async throws(NetworkAdapterError) -> Data {
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let resumed = Mutex(false)
                    connection.receive(
                        minimumIncompleteLength: 1,
                        maximumLength: maxLength
                    ) { content, _, isComplete, error in
                        let shouldResume = resumed.withLock { alreadyResumed in
                            if alreadyResumed {
                                return false
                            }
                            alreadyResumed = true
                            return true
                        }
                        guard shouldResume else {
                            return
                        }
                        if let content, !content.isEmpty {
                            continuation.resume(returning: content)
                        } else if let error {
                            continuation.resume(
                                throwing: NetworkAdapterError.connectionFailed(error.localizedDescription)
                            )
                        } else if isComplete {
                            continuation.resume(returning: Data())
                        } else {
                            continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                        }
                    }
                }
            } onCancel: {
                connection.cancel()
            }
        } catch let adapterError as NetworkAdapterError {
            throw adapterError
        } catch {
            throw .connectionFailed(error.localizedDescription)
        }
    }
}

func waitUntilConnectionReady(
    _ connection: NWConnection,
    queue: DispatchQueue
) async throws(NetworkAdapterError) {
    if Task.isCancelled {
        connection.cancel()
        throw .connectionClosed
    }
    do {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let resumed = Mutex(false)
                connection.stateUpdateHandler = { state in
                    guard let outcome = connectionReadyOutcome(state) else {
                        return
                    }
                    let shouldResume = resumed.withLock { alreadyResumed in
                        guard !alreadyResumed else {
                            return false
                        }
                        alreadyResumed = true
                        return true
                    }
                    guard shouldResume else {
                        return
                    }
                    connection.stateUpdateHandler = nil
                    continuation.resume(with: outcome)
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    } catch let adapterError as NetworkAdapterError {
        throw adapterError
    } catch {
        throw .connectionFailed(error.localizedDescription)
    }
}

private func connectionReadyOutcome(_ state: NWConnection.State) -> Result<Void, NetworkAdapterError>? {
    switch state {
    case .ready:
        .success(())
    case let .failed(error), let .waiting(error):
        .failure(.connectionFailed(error.localizedDescription))
    case .cancelled:
        .failure(.connectionClosed)
    case .setup, .preparing:
        nil
    @unknown default:
        nil
    }
}

func startListenerAndAwaitPort(
    _ nwListener: NWListener,
    queue: DispatchQueue
) async throws(NetworkAdapterError) -> UInt16 {
    do {
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
                let resumed = Mutex(false)
                nwListener.stateUpdateHandler = { state in
                    guard let outcome = listenerStateOutcome(state, port: nwListener.port?.rawValue) else {
                        return
                    }
                    let shouldResume = resumed.withLock { alreadyResumed in
                        guard !alreadyResumed else {
                            return false
                        }
                        alreadyResumed = true
                        return true
                    }
                    guard shouldResume else {
                        return
                    }
                    continuation.resume(with: outcome)
                }
                nwListener.start(queue: queue)
            }
        } onCancel: {
            nwListener.cancel()
        }
    } catch let adapterError as NetworkAdapterError {
        throw adapterError
    } catch {
        throw .listenerFailed(error.localizedDescription)
    }
}

private func listenerStateOutcome(
    _ state: NWListener.State,
    port: UInt16?
) -> Result<UInt16, NetworkAdapterError>? {
    switch state {
    case .ready:
        if let port, port > 0 {
            .success(port)
        } else {
            .failure(.listenerFailed("listener became ready without a bound port"))
        }
    case let .failed(error):
        .failure(.listenerFailed(error.localizedDescription))
    case .cancelled:
        .failure(.listenerFailed("listener cancelled"))
    case .setup, .waiting:
        nil
    @unknown default:
        nil
    }
}

func makeHostNWListener(port: UInt16, localHost: NWEndpoint.Host? = nil) throws(NetworkAdapterError) -> NWListener {
    let parameters = try makeHostQuicParameters()
    do {
        if let localHost {
            let localPort: NWEndpoint.Port = port == 0 ? .any : NWEndpoint.Port(integerLiteral: port)
            parameters.requiredLocalEndpoint = .hostPort(host: localHost, port: localPort)
            return try NWListener(using: parameters)
        }
        if port == 0 {
            return try NWListener(using: parameters, on: .any)
        }
        guard let specificPort = NWEndpoint.Port(rawValue: port) else {
            throw NetworkAdapterError.listenerFailed("invalid port \(port)")
        }
        return try NWListener(using: parameters, on: specificPort)
    } catch let adapterError as NetworkAdapterError {
        throw adapterError
    } catch {
        throw .listenerFailed(error.localizedDescription)
    }
}

func parseNoiseClientName(from payload: Data) -> String? {
    guard !payload.isEmpty,
          payload.count <= ControlMessage.maxNameBytes,
          let decoded = String(bytes: payload, encoding: .utf8)
    else {
        return nil
    }
    let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

struct ResponderHandshakeOutput {
    let clientPayload: Data
    let message2: Data
    let transport: TransportSession
    let mediaSubsession: DualWebSocketSubsession?
}

func runResponderNoiseHandshake(
    hostStaticKey: NoisePrivateKey,
    pattern: NoisePattern,
    preSharedKey: NoisePreSharedKey?,
    noiseMessage1: Data,
    deriveMediaSubsession: Bool = false
) throws(NetworkAdapterError) -> ResponderHandshakeOutput {
    do {
        var responder = try HandshakeState(
            pattern: pattern,
            role: .responder,
            localStatic: hostStaticKey,
            prologue: HostQuicConfiguration.protocolPrologue,
            preSharedKey: preSharedKey
        )
        let clientPayload = try responder.readMessage(noiseMessage1)
        let message2 = try responder.writeMessage()
        if deriveMediaSubsession {
            let finalized = try responder.finalizeDualWebSocket(
                maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes
            )
            return ResponderHandshakeOutput(
                clientPayload: clientPayload,
                message2: message2,
                transport: finalized.controlSession,
                mediaSubsession: finalized.mediaSubsession
            )
        }
        let transport = try responder.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        return ResponderHandshakeOutput(
            clientPayload: clientPayload,
            message2: message2,
            transport: transport,
            mediaSubsession: nil
        )
    } catch {
        throw .noise(error)
    }
}

func makeHostQuicParameters() throws(NetworkAdapterError) -> NWParameters {
    let identity = try EphemeralQuicIdentity.generate()
    guard let secIdentity = sec_identity_create(identity.secIdentity) else {
        throw .identityGenerationFailed("sec_identity_create returned nil")
    }
    let quicOptions = NWProtocolQUIC.Options(alpn: [HostQuicConfiguration.alpn])
    quicOptions.direction = .bidirectional
    sec_protocol_options_set_local_identity(quicOptions.securityProtocolOptions, secIdentity)
    return NWParameters(quic: quicOptions)
}

func makeClientQuicParameters(to endpoint: NWEndpoint, queue: DispatchQueue) -> NWParameters {
    let quicOptions = NWProtocolQUIC.Options(alpn: [HostQuicConfiguration.alpn])
    quicOptions.direction = .bidirectional
    // Outer QUIC TLS carries an ephemeral self-signed host identity; CryptoNoise authenticates peers.
    sec_protocol_options_set_verify_block(
        quicOptions.securityProtocolOptions,
        { _, _, complete in
            complete(true)
        },
        queue
    )
    let parameters = NWParameters(quic: quicOptions)
    parameters.requiredLocalEndpoint = freshEphemeralLocalEndpoint(toward: endpoint)
    return parameters
}

/// Network.framework can give a dial the local port of an earlier flow with the swapped port pair.
/// Then a second dial to the same Host fails with EADDRINUSE. A required local endpoint stops this.
private func freshEphemeralLocalEndpoint(toward endpoint: NWEndpoint) -> NWEndpoint? {
    guard case let .hostPort(host, _) = endpoint else {
        return nil
    }
    switch host {
    case .ipv4:
        return .hostPort(host: .ipv4(.any), port: .any)
    case .ipv6, .name:
        return .hostPort(host: .ipv6(.any), port: .any)
    @unknown default:
        return nil
    }
}
