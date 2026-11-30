import CoreProtocol
import CryptoNoise
import Foundation
import Network

public actor ClientQuicTransport {
    public typealias ProvisionalSASObserver = @Sendable (String) async -> Void

    public let clientStaticKey: NoisePrivateKey

    private let queue: DispatchQueue
    private var sessionID: UUID?
    private var channel: QuicStreamChannel?
    private var handshakeChannel: QuicStreamChannel?
    private var transport: TransportSession?
    private var isReceiving = false
    private var receiveWaiters: [CheckedContinuation<Void, Never>] = []

    var isReceivingFrame: Bool {
        isReceiving
    }

    var queuedReceiveWaiterCount: Int {
        receiveWaiters.count
    }

    public init(clientStaticKey: NoisePrivateKey = NoisePrivateKey()) {
        self.clientStaticKey = clientStaticKey
        queue = DispatchQueue(label: "uk.co.comonad.vetro.client.quic")
    }

    public var shortAuthenticationString: String? {
        transport?.shortAuthenticationString
    }

    public var isConnected: Bool {
        channel != nil && transport != nil
    }

    public func pair(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        clientName: String = "Vetro Client",
        onProvisionalSAS: ProvisionalSASObserver? = nil
    ) async throws(NetworkAdapterError) -> String {
        let ticketID = PairingTicket.deriveTicketID(from: preSharedKey)
        let request = HandshakeRequest(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            pattern: .ikPSK2,
            preSharedKey: preSharedKey,
            clientPayload: Data(clientName.utf8),
            onProvisionalSAS: onProvisionalSAS,
            makeWireHeader: { message1 in
                .pairing(ticketID: ticketID, noiseMessage1: message1)
            }
        )
        return try await performHandshake(request)
    }

    public func pair(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        clientName: String = "Vetro Client",
        onProvisionalSAS: ProvisionalSASObserver? = nil
    ) async throws(NetworkAdapterError) -> String {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw .connectionFailed("invalid port \(port)")
        }
        return try await pair(
            endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
            hostPublicKey: hostPublicKey,
            preSharedKey: preSharedKey,
            clientName: clientName,
            onProvisionalSAS: onProvisionalSAS
        )
    }

    public func connect(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        let request = HandshakeRequest(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            pattern: .ik,
            preSharedKey: nil,
            clientPayload: Data(),
            onProvisionalSAS: nil,
            makeWireHeader: { message1 in
                .reconnect(noiseMessage1: message1)
            }
        )
        return try await performHandshake(request)
    }

    public func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw .connectionFailed("invalid port \(port)")
        }
        return try await connect(
            endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
            hostPublicKey: hostPublicKey
        )
    }

    public func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        guard let activeChannel = channel, var activeTransport = transport else {
            throw .connectionClosed
        }
        let ciphertext: Data
        do {
            ciphertext = try activeTransport.encrypt(frame.encode())
        } catch {
            throw .noise(error)
        }
        transport = activeTransport
        try await activeChannel.sendLengthPrefixedCiphertext(ciphertext)
    }

    public func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        guard let expectedSessionID = sessionID, let activeChannel = channel, transport != nil else {
            throw .connectionClosed
        }
        await acquireReceiveTurn()
        defer { releaseReceiveTurn() }
        guard !Task.isCancelled, sessionID == expectedSessionID, transport != nil else {
            throw .connectionClosed
        }
        let ciphertext = try await activeChannel.readLengthPrefixedCiphertext()
        guard sessionID == expectedSessionID, var latestTransport = transport else {
            throw .connectionClosed
        }
        let plaintext: Data
        do {
            plaintext = try latestTransport.decrypt(ciphertext)
        } catch {
            transport = latestTransport
            throw .noise(error)
        }
        transport = latestTransport
        do {
            return try WireFrame.decode(plaintext)
        } catch {
            throw .protocolViolation(error)
        }
    }

    public func close() async {
        let existingChannel = channel
        let pendingHandshakeChannel = handshakeChannel
        sessionID = nil
        channel = nil
        handshakeChannel = nil
        transport = nil
        await existingChannel?.close()
        await pendingHandshakeChannel?.close()
    }

    private func acquireReceiveTurn() async {
        if !isReceiving {
            isReceiving = true
            return
        }
        await withCheckedContinuation { continuation in
            receiveWaiters.append(continuation)
        }
    }

    private func releaseReceiveTurn() {
        if !receiveWaiters.isEmpty {
            let next = receiveWaiters.removeFirst()
            next.resume()
        } else {
            isReceiving = false
        }
    }

    private struct HandshakeRequest {
        let endpoint: NWEndpoint
        let hostPublicKey: NoisePublicKey
        let pattern: NoisePattern
        let preSharedKey: NoisePreSharedKey?
        let clientPayload: Data
        let onProvisionalSAS: ProvisionalSASObserver?
        let makeWireHeader: (Data) -> HandshakeClientMessage
    }

    private func performHandshake(_ request: HandshakeRequest) async throws(NetworkAdapterError) -> String {
        await close()
        let parameters = makeClientQuicParameters(queue: queue)
        let connection = NWConnection(to: request.endpoint, using: parameters)
        try await waitUntilConnectionReady(connection, queue: queue)
        let streamChannel = QuicStreamChannel(connection: connection)
        handshakeChannel = streamChannel

        do throws(NetworkAdapterError) {
            var initiator = try makeInitiator(
                pattern: request.pattern,
                hostPublicKey: request.hostPublicKey,
                preSharedKey: request.preSharedKey
            )
            let message1 = try writeInitiatorMessage1(&initiator, payload: request.clientPayload)
            let wireHeader = try request.makeWireHeader(message1).encode()
            try await streamChannel.sendRaw(wireHeader)

            let response = try await HandshakeServerResponse.read(from: streamChannel)
            var session: TransportSession
            switch response {
            case let .rejected(code):
                throw NetworkAdapterError.from(rejectionCode: code)
            case let .accepted(message2):
                session = try finishInitiatorHandshake(&initiator, message2: message2)
            }
            if let onProvisionalSAS = request.onProvisionalSAS {
                await onProvisionalSAS(session.shortAuthenticationString)
            }
            let confirmCiphertext = try encryptHandshakeMessage(&session, plaintext: HandshakeConfirmation.clientTag)
            try await streamChannel.sendLengthPrefixedCiphertext(confirmCiphertext)

            let finalResponse = try await HandshakeFinalResponse.read(from: streamChannel)
            switch finalResponse {
            case let .rejected(code):
                throw NetworkAdapterError.from(rejectionCode: code)
            case let .ready(encryptedAck):
                let ackPlaintext = try decryptHandshakeMessage(&session, ciphertext: encryptedAck)
                guard ackPlaintext == HandshakeConfirmation.serverReadyTag else {
                    throw NetworkAdapterError.noise(.authenticationFailed)
                }
            }
            handshakeChannel = nil
            sessionID = UUID()
            channel = streamChannel
            transport = session
            return session.shortAuthenticationString
        } catch {
            if handshakeChannel === streamChannel {
                handshakeChannel = nil
            }
            await streamChannel.close()
            throw error
        }
    }

    private func encryptHandshakeMessage(
        _ session: inout TransportSession,
        plaintext: Data
    ) throws(NetworkAdapterError) -> Data {
        do {
            return try session.encrypt(plaintext)
        } catch {
            throw .noise(error)
        }
    }

    private func decryptHandshakeMessage(
        _ session: inout TransportSession,
        ciphertext: Data
    ) throws(NetworkAdapterError) -> Data {
        do {
            return try session.decrypt(ciphertext)
        } catch {
            throw .noise(error)
        }
    }

    private func makeInitiator(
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

    private func writeInitiatorMessage1(
        _ initiator: inout HandshakeState,
        payload: Data
    ) throws(NetworkAdapterError) -> Data {
        do {
            return try initiator.writeMessage(payload: payload)
        } catch {
            throw .noise(error)
        }
    }

    private func finishInitiatorHandshake(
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
