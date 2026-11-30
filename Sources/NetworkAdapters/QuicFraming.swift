import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization

public enum HandshakeWireMode: UInt8, Equatable, Sendable {
    case pairing = 0x01
    case reconnect = 0x02
}

public enum HandshakeClientMessage: Equatable, Sendable {
    case pairing(ticketID: Data, noiseMessage1: Data)
    case reconnect(noiseMessage1: Data)

    public func encode() throws(NetworkAdapterError) -> Data {
        switch self {
        case let .pairing(ticketID, message1):
            guard ticketID.count == PairingTicket.ticketIDByteCount else {
                throw .invalidHandshakeHeader
            }
            guard message1.count <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: message1.count)
            }
            var data = Data(capacity: 1 + ticketID.count + 2 + message1.count)
            data.append(HandshakeWireMode.pairing.rawValue)
            data.append(ticketID)
            data.append(contentsOf: bigEndianUInt16(UInt16(message1.count)))
            data.append(message1)
            return data
        case let .reconnect(message1):
            guard message1.count <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: message1.count)
            }
            var data = Data(capacity: 1 + 2 + message1.count)
            data.append(HandshakeWireMode.reconnect.rawValue)
            data.append(contentsOf: bigEndianUInt16(UInt16(message1.count)))
            data.append(message1)
            return data
        }
    }
}

public enum HandshakeServerResponse: Equatable, Sendable {
    case accepted(noiseMessage2: Data)
    case rejected(HandshakeRejectionCode)

    private static let acceptedStatusByte: UInt8 = 0x00

    public func encode() throws(NetworkAdapterError) -> Data {
        switch self {
        case let .accepted(message2):
            guard message2.count <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: message2.count)
            }
            var data = Data(capacity: 3 + message2.count)
            data.append(Self.acceptedStatusByte)
            data.append(contentsOf: bigEndianUInt16(UInt16(message2.count)))
            data.append(message2)
            return data
        case let .rejected(code):
            return Data([code.rawValue])
        }
    }

    public static func read(from channel: QuicStreamChannel) async throws(NetworkAdapterError) -> Self {
        let statusData = try await channel.readExact(count: 1)
        guard let statusByte = statusData.first else {
            throw .connectionClosed
        }
        if statusByte == acceptedStatusByte {
            let lengthBytes = try await channel.readExact(count: 2)
            let length = decodeBigEndianUInt16(lengthBytes)
            guard length <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: length)
            }
            let message2 = try await channel.readExact(count: length)
            return .accepted(noiseMessage2: message2)
        }
        guard let code = HandshakeRejectionCode(rawValue: statusByte) else {
            throw .invalidHandshakeHeader
        }
        return .rejected(code)
    }
}

public actor QuicStreamChannel {
    public static let maxPlaintextFrameBytes = ChannelKind.video.maxPayloadBytes + WireFrame.headerByteCount
    public static let maxCiphertextFrameBytes = maxPlaintextFrameBytes + CipherState.tagByteCount

    private let connection: NWConnection
    private var readBuffer = Data()
    private var isClosed = false

    public init(connection: NWConnection) {
        self.connection = connection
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
        }
    }

    public func sendLengthPrefixedCiphertext(_ ciphertext: Data) async throws(NetworkAdapterError) {
        guard ciphertext.count <= Self.maxCiphertextFrameBytes else {
            throw .messageTooLarge(maxBytes: Self.maxCiphertextFrameBytes, actual: ciphertext.count)
        }
        var packet = Data(capacity: 4 + ciphertext.count)
        packet.append(contentsOf: bigEndianUInt32(UInt32(ciphertext.count)))
        packet.append(ciphertext)
        try await sendRaw(packet)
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
        guard !isClosed else {
            throw .connectionClosed
        }
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: data, completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: NetworkAdapterError.connectionFailed(error.localizedDescription))
                    } else {
                        continuation.resume()
                    }
                })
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
    do {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let resumed = Mutex(false)
                connection.stateUpdateHandler = { state in
                    let outcome: Result<Void, NetworkAdapterError>? = switch state {
                    case .ready:
                        .success(())
                    case let .failed(error):
                        .failure(.connectionFailed(error.localizedDescription))
                    case .cancelled:
                        .failure(.connectionClosed)
                    case .setup, .waiting, .preparing:
                        nil
                    @unknown default:
                        nil
                    }
                    guard let outcome else {
                        return
                    }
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
                    switch outcome {
                    case .success:
                        continuation.resume()
                    case let .failure(error):
                        continuation.resume(throwing: error)
                    }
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

func startListenerAndAwaitPort(
    _ nwListener: NWListener,
    queue: DispatchQueue
) async throws(NetworkAdapterError) -> UInt16 {
    do {
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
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

func makeHostNWListener(port: UInt16) throws(NetworkAdapterError) -> NWListener {
    let parameters = try makeHostQuicParameters()
    do {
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
}

func runResponderNoiseHandshake(
    hostStaticKey: NoisePrivateKey,
    pattern: NoisePattern,
    preSharedKey: NoisePreSharedKey?,
    noiseMessage1: Data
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
        let transport = try responder.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        return ResponderHandshakeOutput(
            clientPayload: clientPayload,
            message2: message2,
            transport: transport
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

func makeClientQuicParameters(queue: DispatchQueue) -> NWParameters {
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
    return NWParameters(quic: quicOptions)
}

private func bigEndianUInt16(_ value: UInt16) -> [UInt8] {
    [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
}

private func bigEndianUInt32(_ value: UInt32) -> [UInt8] {
    [
        UInt8((value >> 24) & 0xFF),
        UInt8((value >> 16) & 0xFF),
        UInt8((value >> 8) & 0xFF),
        UInt8(value & 0xFF)
    ]
}

private func decodeBigEndianUInt16(_ data: Data) -> Int {
    let high = Int(data[data.startIndex]) << 8
    let low = Int(data[data.index(after: data.startIndex)])
    return high | low
}

private func decodeBigEndianUInt32(_ data: Data) -> Int {
    let i0 = data.startIndex
    let i1 = data.index(after: i0)
    let i2 = data.index(after: i1)
    let i3 = data.index(after: i2)
    let value = (UInt32(data[i0]) << 24)
        | (UInt32(data[i1]) << 16)
        | (UInt32(data[i2]) << 8)
        | UInt32(data[i3])
    return Int(value)
}
