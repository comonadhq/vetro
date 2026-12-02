import CoreProtocol
import CryptoNoise
import Foundation
import Network

public actor ClientQuicTransport {
    public typealias ProvisionalSASObserver = @Sendable (String) async -> Void

    public let clientStaticKey: NoisePrivateKey

    let queue: DispatchQueue
    var sessionID: UUID?
    var channel: QuicStreamChannel?
    var handshakeChannel: QuicStreamChannel?
    var pendingConnection: NWConnection?
    var transport: TransportSession?
    private var isReceiving = false
    private var receiveWaiters: [CheckedContinuation<Void, Never>] = []
    private var isSending = false
    private var sendWaiters: [CheckedContinuation<Void, Never>] = []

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
        guard let expectedSessionID = sessionID, channel != nil, transport != nil else {
            throw .connectionClosed
        }
        await acquireSendTurn()
        defer { releaseSendTurn() }
        guard !Task.isCancelled,
              sessionID == expectedSessionID,
              let activeChannel = channel,
              var activeTransport = transport
        else {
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
        await withCheckedContinuation { receiveWaiters.append($0) }
    }

    private func releaseReceiveTurn() {
        if !receiveWaiters.isEmpty {
            receiveWaiters.removeFirst().resume()
        } else {
            isReceiving = false
        }
    }

    private func acquireSendTurn() async {
        if !isSending {
            isSending = true
            return
        }
        await withCheckedContinuation { sendWaiters.append($0) }
    }

    private func releaseSendTurn() {
        if !sendWaiters.isEmpty {
            sendWaiters.removeFirst().resume()
        } else {
            isSending = false
        }
    }

    struct HandshakeRequest: Sendable {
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
