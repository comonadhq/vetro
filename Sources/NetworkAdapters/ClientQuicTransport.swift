import CoreProtocol
import CryptoNoise
import Foundation
import Network
import TransportCore

public actor ClientQuicTransport {
    public typealias ProvisionalSASObserver = @Sendable (String) async -> Void

    struct InboundWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Result<WireFrame, NetworkAdapterError>, Never>
    }

    struct QueuedOutboundControl {
        let frame: WireFrame
        let continuation: CheckedContinuation<Result<Void, NetworkAdapterError>, Never>
    }

    public let clientStaticKey: NoisePrivateKey
    let writeTimeoutSeconds: TimeInterval
    let idleTimeoutSeconds: TimeInterval
    let answerTimeoutSeconds: TimeInterval

    let queue: DispatchQueue
    var sessionID: UUID?
    var channel: QuicStreamChannel?
    var handshakeChannel: QuicStreamChannel?
    var pendingConnection: NWConnection?
    var transport: TransportSession?
    var inboundControlQueue: [WireFrame] = []
    var inboundMediaQueues = MediaLaneQueues(videoPolicy: .boundedFIFO(maxFrames: 8))
    var outboundControlQueue: [QueuedOutboundControl] = []
    var outboundMediaQueues = MediaLaneQueues()
    var inboundWaiters: [InboundWaiter] = []
    var inboundTerminalError: NetworkAdapterError?
    var writerWaiter: CheckedContinuation<Void, Never>?
    var outboundBulkWaiters: [CheckedContinuation<Result<Void, NetworkAdapterError>, Never>] = []
    var inboundBulkWaiters: [CheckedContinuation<Bool, Never>] = []
    var writerTask: Task<Void, Never>?
    var readerTask: Task<Void, Never>?
    var writeInterceptor: (
        @Sendable (
            Data,
            @escaping @Sendable () async throws(NetworkAdapterError) -> Void
        ) async throws(NetworkAdapterError) -> Void
    )?

    var isReceivingFrame: Bool {
        !inboundWaiters.isEmpty
    }

    var queuedReceiveWaiterCount: Int {
        max(0, inboundWaiters.count - 1)
    }

    var queuedInboundMediaCount: Int {
        inboundMediaQueues.snapshot.totalPendingFrames
    }

    public init(
        clientStaticKey: NoisePrivateKey = NoisePrivateKey(),
        writeTimeoutSeconds: TimeInterval = 15.0,
        idleTimeoutSeconds: TimeInterval = 30.0,
        answerTimeoutSeconds: TimeInterval = 10.0
    ) {
        self.clientStaticKey = clientStaticKey
        self.writeTimeoutSeconds = max(0.05, writeTimeoutSeconds)
        self.idleTimeoutSeconds = max(1, idleTimeoutSeconds)
        self.answerTimeoutSeconds = max(0.05, answerTimeoutSeconds)
        queue = DispatchQueue(label: "uk.co.comonad.vetro.client.quic")
    }

    func setWriteInterceptorForTesting(
        _ interceptor: (
            @Sendable (
                Data,
                @escaping @Sendable () async throws(NetworkAdapterError) -> Void
            ) async throws(NetworkAdapterError) -> Void
        )?
    ) {
        writeInterceptor = interceptor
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
        clientName: String = "Vetro",
        approvalWait: PairingApprovalWait = .default,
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
            approvalWait: approvalWait,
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
        clientName: String = "Vetro",
        approvalWait: PairingApprovalWait = .default,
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
            approvalWait: approvalWait,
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
            clientPayload: HandshakeWireMode.reconnect.sealedKind,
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
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        guard let expectedSessionID = sessionID, channel != nil, transport != nil else {
            throw .connectionClosed
        }
        if frame.channel.webSocketLane == .media {
            try await enqueueOutboundMediaFrame(frame, sessionID: expectedSessionID)
            return
        }
        try await enqueueOutboundControlFrame(frame, sessionID: expectedSessionID)
    }

    public func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !inboundControlQueue.isEmpty {
            return inboundControlQueue.removeFirst()
        }
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        if let mediaFrame = dequeueInboundMediaFrame() {
            return mediaFrame
        }
        guard !Task.isCancelled, sessionID != nil, channel != nil, transport != nil else {
            throw .connectionClosed
        }
        let waiterID = UUID()
        let result: Result<WireFrame, NetworkAdapterError> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !inboundControlQueue.isEmpty {
                    continuation.resume(returning: .success(inboundControlQueue.removeFirst()))
                } else if let terminalError = inboundTerminalError {
                    continuation.resume(returning: .failure(terminalError))
                } else if let mediaFrame = dequeueInboundMediaFrame() {
                    continuation.resume(returning: .success(mediaFrame))
                } else if Task.isCancelled || sessionID == nil || channel == nil {
                    continuation.resume(returning: .failure(.connectionClosed))
                } else {
                    inboundWaiters.append(InboundWaiter(id: waiterID, continuation: continuation))
                }
            }
        } onCancel: {
            Task {
                await self.cancelInboundWaiter(id: waiterID)
            }
        }
        return try result.get()
    }

    public func flushInboundAudio() {
        inboundMediaQueues.flushAudio()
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
            clientPayload: HandshakeWireMode.probe.sealedKind,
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
        stopActiveSessionLoops(cause: .connectionClosed, clearControlQueue: true)
        sessionID = nil
        channel = nil
        handshakeChannel = nil
        pendingConnection = nil
        transport = nil
        preReadyConnection?.cancel()
        await existingChannel?.close()
        await pendingHandshakeChannel?.close()
    }

    struct HandshakeRequest: Sendable {
        let endpoint: NWEndpoint
        let hostPublicKey: NoisePublicKey
        let pattern: NoisePattern
        let preSharedKey: NoisePreSharedKey?
        let clientPayload: Data
        let onProvisionalSAS: ProvisionalSASObserver?
        let approvalWait: PairingApprovalWait
        let keepSessionOpen: Bool
        let makeWireHeader: @Sendable (Data) -> HandshakeClientMessage

        init(
            endpoint: NWEndpoint,
            hostPublicKey: NoisePublicKey,
            pattern: NoisePattern,
            preSharedKey: NoisePreSharedKey?,
            clientPayload: Data,
            onProvisionalSAS: ProvisionalSASObserver?,
            approvalWait: PairingApprovalWait = .default,
            keepSessionOpen: Bool = true,
            makeWireHeader: @escaping @Sendable (Data) -> HandshakeClientMessage
        ) {
            self.endpoint = endpoint
            self.hostPublicKey = hostPublicKey
            self.pattern = pattern
            self.preSharedKey = preSharedKey
            self.clientPayload = clientPayload
            self.onProvisionalSAS = onProvisionalSAS
            self.approvalWait = approvalWait
            self.keepSessionOpen = keepSessionOpen
            self.makeWireHeader = makeWireHeader
        }
    }
}
