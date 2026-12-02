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
    private var pendingConnection: NWConnection?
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
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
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
        return try await performHandshake(request, deadline: deadlineFromNow(seconds: timeoutSeconds))
    }

    public func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
    ) async throws(NetworkAdapterError) -> String {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw .connectionFailed("invalid port \(port)")
        }
        return try await connect(
            endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds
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

    public func probe(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
    ) async throws(NetworkAdapterError) -> (shortAuthenticationString: String, latencyMs: Int) {
        let start = ContinuousClock.now
        let request = HandshakeRequest(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            pattern: .ik,
            preSharedKey: nil,
            clientPayload: Data(),
            onProvisionalSAS: nil,
            keepSessionOpen: false,
            makeWireHeader: { message1 in
                .probe(noiseMessage1: message1)
            }
        )
        let sas = try await performHandshake(request, deadline: deadlineFromNow(seconds: timeoutSeconds))
        let elapsed = ContinuousClock.now - start
        let ms = Int(
            Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        )
        return (sas, max(0, ms))
    }

    public func probe(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
    ) async throws(NetworkAdapterError) -> (shortAuthenticationString: String, latencyMs: Int) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw .connectionFailed("invalid port \(port)")
        }
        return try await probe(
            endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort),
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds
        )
    }

    public func close() async {
        let existingChannel = channel
        let pendingHandshakeChannel = handshakeChannel
        let preReadyConnection = pendingConnection
        sessionID = nil
        channel = nil
        handshakeChannel = nil
        pendingConnection = nil
        transport = nil
        preReadyConnection?.cancel()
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

    fileprivate struct HandshakeRequest: Sendable {
        let endpoint: NWEndpoint
        let hostPublicKey: NoisePublicKey
        let pattern: NoisePattern
        let preSharedKey: NoisePreSharedKey?
        let clientPayload: Data
        let onProvisionalSAS: ProvisionalSASObserver?
        let keepSessionOpen: Bool
        let makeWireHeader: @Sendable (Data) -> HandshakeClientMessage

        init(
            endpoint: NWEndpoint,
            hostPublicKey: NoisePublicKey,
            pattern: NoisePattern,
            preSharedKey: NoisePreSharedKey?,
            clientPayload: Data,
            onProvisionalSAS: ProvisionalSASObserver?,
            keepSessionOpen: Bool = true,
            makeWireHeader: @escaping @Sendable (Data) -> HandshakeClientMessage
        ) {
            self.endpoint = endpoint
            self.hostPublicKey = hostPublicKey
            self.pattern = pattern
            self.preSharedKey = preSharedKey
            self.clientPayload = clientPayload
            self.onProvisionalSAS = onProvisionalSAS
            self.keepSessionOpen = keepSessionOpen
            self.makeWireHeader = makeWireHeader
        }
    }
}

private extension ClientQuicTransport {
    func openReadyStreamChannel(
        to endpoint: NWEndpoint,
        lifetime: CompositeSocketLifetime,
        connectTimeoutSeconds: TimeInterval? = 5.0
    ) async throws(NetworkAdapterError) -> QuicStreamChannel {
        let parameters = makeClientQuicParameters(queue: queue)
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

    func performHandshake(
        _ request: HandshakeRequest,
        deadline: ContinuousClock.Instant? = nil
    ) async throws(NetworkAdapterError) -> String {
        await close()
        let lifetime = CompositeSocketLifetime()
        if let deadline {
            return try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
                try await self.executeHandshake(request, lifetime: lifetime, useConnectTimeout: false)
            }
        }
        do {
            return try await withTaskCancellationHandler {
                try await executeHandshake(request, lifetime: lifetime, useConnectTimeout: true)
            } onCancel: {
                lifetime.abort()
            }
        } catch let error as NetworkAdapterError {
            throw error
        } catch {
            throw .connectionClosed
        }
    }

    func executeHandshake(
        _ request: HandshakeRequest,
        lifetime: CompositeSocketLifetime,
        useConnectTimeout: Bool
    ) async throws(NetworkAdapterError) -> String {
        let streamChannel = try await openReadyStreamChannel(
            to: request.endpoint,
            lifetime: lifetime,
            connectTimeoutSeconds: useConnectTimeout ? 5.0 : nil
        )
        handshakeChannel = streamChannel

        do throws(NetworkAdapterError) {
            var session = try await completeNoiseExchange(request, on: streamChannel)
            let confirmCiphertext = try encryptHandshakeMessage(&session, plaintext: HandshakeConfirmation.clientTag)
            try await streamChannel.sendLengthPrefixedCiphertext(confirmCiphertext)

            let finalResponse = try await HandshakeFinalResponse.read(from: streamChannel)
            try verifyServerReadyResponse(finalResponse, session: &session)
            handshakeChannel = nil
            guard !Task.isCancelled, !lifetime.isAborted else {
                await streamChannel.close()
                throw .connectionClosed
            }
            if request.keepSessionOpen {
                sessionID = UUID()
                channel = streamChannel
                transport = session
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

    func verifyServerReadyResponse(
        _ finalResponse: HandshakeFinalResponse,
        session: inout TransportSession
    ) throws(NetworkAdapterError) {
        switch finalResponse {
        case let .rejected(code):
            throw NetworkAdapterError.from(rejectionCode: code)
        case let .ready(encryptedAck):
            let ackPlaintext = try decryptHandshakeMessage(&session, ciphertext: encryptedAck)
            guard ackPlaintext == HandshakeConfirmation.serverReadyTag else {
                throw NetworkAdapterError.noise(.authenticationFailed)
            }
        }
    }

    func completeNoiseExchange(
        _ request: HandshakeRequest,
        on streamChannel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> TransportSession {
        var initiator = try makeInitiator(
            pattern: request.pattern,
            hostPublicKey: request.hostPublicKey,
            preSharedKey: request.preSharedKey
        )
        let message1 = try writeInitiatorMessage1(&initiator, payload: request.clientPayload)
        let wireHeader = try request.makeWireHeader(message1).encode()
        try await streamChannel.sendRaw(wireHeader)

        let response = try await HandshakeServerResponse.read(from: streamChannel)
        let session: TransportSession
        switch response {
        case let .rejected(code):
            throw NetworkAdapterError.from(rejectionCode: code)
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
