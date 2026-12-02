import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import TransportCore

public struct DualWebSocketEndpoint: Equatable, Sendable {
    public let baseURL: URL
    public let auth: CloudflareTunnelAuth
    public let isQuickTunnel: Bool

    public init(route: TransportRoute, auth: CloudflareTunnelAuth = .none) throws(NetworkAdapterError) {
        switch route {
        case let .cloudflareNamedTunnel(hostname):
            guard let url = URL(string: "wss://\(hostname)") else {
                throw .connectionFailed("invalid Cloudflare Named Tunnel hostname")
            }
            baseURL = url
            self.auth = auth
            isQuickTunnel = false
        case let .cloudflareQuickTunnel(hostname):
            guard let url = URL(string: "wss://\(hostname)") else {
                throw .connectionFailed("invalid Cloudflare Quick Tunnel hostname")
            }
            baseURL = url
            self.auth = .none
            isQuickTunnel = true
        case .localNetwork, .tailscaleDirect:
            throw .connectionFailed("Dual-WSS endpoint requires a Cloudflare route")
        }
    }

    public init(
        loopbackPort: UInt16,
        auth: CloudflareTunnelAuth = .none,
        isQuickTunnel: Bool = false
    ) throws(NetworkAdapterError) {
        guard loopbackPort > 0, let url = URL(string: "ws://127.0.0.1:\(loopbackPort)") else {
            throw .connectionFailed("invalid loopback port")
        }
        baseURL = url
        self.auth = auth
        self.isQuickTunnel = isQuickTunnel
    }

    func url(forPath path: String) throws(NetworkAdapterError) -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw .connectionFailed("malformed Dual-WSS base URL")
        }
        let scheme = components.scheme?.lowercased() ?? ""
        let host = components.host?.lowercased() ?? ""
        let isLoopback = host == "127.0.0.1" || host == "::1" || host == "localhost"
        guard scheme == "wss" || (scheme == "ws" && isLoopback) else {
            throw .connectionFailed("non-loopback Dual-WSS connections must use wss://")
        }
        components.path = path
        guard let resolved = components.url else {
            throw .connectionFailed("failed to build Dual-WSS path URL")
        }
        return resolved
    }
}

public struct DualWebSocketHandshakeResult: Equatable, Sendable {
    public let shortAuthenticationString: String
    public let hostPublicKey: NoisePublicKey

    public init(shortAuthenticationString: String, hostPublicKey: NoisePublicKey) {
        self.shortAuthenticationString = shortAuthenticationString
        self.hostPublicKey = hostPublicKey
    }
}

public struct DualWebSocketProbeResult: Equatable, Sendable {
    public let shortAuthenticationString: String
    public let latencyMs: Int

    public init(shortAuthenticationString: String, latencyMs: Int) {
        self.shortAuthenticationString = shortAuthenticationString
        self.latencyMs = latencyMs
    }
}

public actor ClientDualWebSocketTransport {
    public static let defaultMaxPendingMediaFrames = 2

    struct InboundWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Result<WireFrame, NetworkAdapterError>, Never>
    }

    struct QueuedControlSend {
        let frame: WireFrame
        let continuation: CheckedContinuation<Result<Void, NetworkAdapterError>, Never>?
    }

    public let clientStaticKey: NoisePrivateKey
    let maxPendingMediaFrames: Int
    let heartbeatPolicy: ControlHeartbeatPolicy

    var sessionGeneration = UUID()
    var urlSession: URLSession?
    var delegate: DualWebSocketSessionDelegate?
    var controlTask: URLSessionWebSocketTask?
    var mediaTask: URLSessionWebSocketTask?
    var controlTransport: TransportSession?
    var mediaSendTransport: TransportSession?
    var mediaReceiveTransport: TransportSession?
    var controlQueue: [WireFrame] = []
    var mediaQueue: [WireFrame] = []
    var pendingRevocationFrame: WireFrame?
    var inboundWaiters: [InboundWaiter] = []
    var inboundTerminalError: NetworkAdapterError?
    var controlReaderTask: Task<Void, Never>?
    var mediaReaderTask: Task<Void, Never>?
    var controlWriterTask: Task<Void, Never>?
    var activeControlPrefetch: FirstControlReadBox?
    var controlSendQueue: [QueuedControlSend] = []
    var controlSendWaiter: CheckedContinuation<Void, Never>?
    var isSendingMedia = false
    var mediaSendWaiters: [CheckedContinuation<Void, Never>] = []
    var heartbeatTask: Task<Void, Never>?
    var controlHeartbeat: ControlHeartbeat?
    var isClosing = false
    var dropOutboundHeartbeatPongs = false
    var controlWriteInterceptor: (
        @Sendable (
            Data,
            @escaping @Sendable () async throws(NetworkAdapterError) -> Void
        ) async throws(NetworkAdapterError) -> Void
    )?
    public internal(set) var droppedInboundMediaFrameCount: UInt64 = 0

    var hasOpenLanes: Bool {
        controlTask != nil || mediaTask != nil || urlSession != nil
    }

    var queuedMediaFrameCount: Int {
        mediaQueue.count
    }

    var queuedControlFrameCount: Int {
        controlQueue.count
    }

    public init(
        clientStaticKey: NoisePrivateKey,
        maxPendingMediaFrames: Int = defaultMaxPendingMediaFrames,
        heartbeatPolicy: ControlHeartbeatPolicy = .default
    ) {
        self.clientStaticKey = clientStaticKey
        self.maxPendingMediaFrames = max(1, maxPendingMediaFrames)
        self.heartbeatPolicy = heartbeatPolicy
    }

    func setDropOutboundHeartbeatPongsForTesting(_ drop: Bool) {
        dropOutboundHeartbeatPongs = drop
    }

    func setControlWriteInterceptorForTesting(
        _ interceptor: (
            @Sendable (
                Data,
                @escaping @Sendable () async throws(NetworkAdapterError) -> Void
            ) async throws(NetworkAdapterError) -> Void
        )?
    ) {
        controlWriteInterceptor = interceptor
    }

    func cancelMediaLaneForTesting() {
        mediaTask?.cancel(with: .goingAway, reason: nil)
    }

    public func pair(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        ticketID: Data,
        preSharedKey: NoisePreSharedKey,
        clientName: String = "Vetro Client",
        timeoutSeconds: TimeInterval = 30.0,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver? = nil
    ) async throws(NetworkAdapterError) -> DualWebSocketHandshakeResult {
        try await establishSession(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            mode: .pairing(
                ticketID: ticketID,
                preSharedKey: preSharedKey,
                clientName: clientName,
                onProvisionalSAS: onProvisionalSAS
            ),
            timeoutSeconds: timeoutSeconds
        )
    }

    public func connect(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 15.0
    ) async throws(NetworkAdapterError) -> DualWebSocketHandshakeResult {
        try await establishSession(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            mode: .reconnect,
            timeoutSeconds: timeoutSeconds
        )
    }

    private struct ProbeExecutionContext {
        let endpoint: DualWebSocketEndpoint
        let hostPublicKey: NoisePublicKey
        let session: URLSession
        let delegate: DualWebSocketSessionDelegate
        let startedAt: ContinuousClock.Instant
        let deadline: ContinuousClock.Instant
        let timeoutSeconds: TimeInterval
        let lifetime: CompositeSocketLifetime
    }

    public func probe(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
    ) async throws(NetworkAdapterError) -> DualWebSocketProbeResult {
        let clampedTimeout = max(0.05, timeoutSeconds)
        let startedAt = ContinuousClock.now
        let deadline = deadlineFromNow(seconds: clampedTimeout)
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let session = makeURLSession(delegate: sessionDelegate, timeoutSeconds: clampedTimeout)
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { session.invalidateAndCancel() })
        defer { session.invalidateAndCancel() }
        let context = ProbeExecutionContext(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            session: session,
            delegate: sessionDelegate,
            startedAt: startedAt,
            deadline: deadline,
            timeoutSeconds: clampedTimeout,
            lifetime: lifetime
        )

        return try await withSocketDeadline(deadline, lifetime: lifetime) { [self] in
            try await self.executeProbe(context)
        }
    }

    private func executeProbe(
        _ context: ProbeExecutionContext
    ) async throws(NetworkAdapterError) -> DualWebSocketProbeResult {
        let controlWS = try openWebSocketTask(
            session: context.session,
            endpoint: context.endpoint,
            path: HostDualWebSocketServer.controlPath,
            timeoutSeconds: context.timeoutSeconds
        )
        context.lifetime.register(abort: { controlWS.cancel(with: .normalClosure, reason: nil) })
        defer { controlWS.cancel(with: .normalClosure, reason: nil) }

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
        let clientWire = try HandshakeClientMessage.probe(noiseMessage1: message1).encode()
        try await sendBinary(clientWire, on: controlWS, delegate: context.delegate, deadline: context.deadline)
        let serverRespBytes = try await receiveBinary(
            on: controlWS,
            delegate: context.delegate,
            deadline: context.deadline
        )
        let serverResponse = try HandshakeServerResponse.decode(serverRespBytes)
        let message2 = try extractAcceptedMessage2(serverResponse)
        var finalized = try completeInitiatorHandshake(handshake: &handshake, message2: message2)
        try await completeControlConfirmation(
            on: controlWS,
            transport: &finalized.controlSession,
            delegate: context.delegate,
            deadline: context.deadline
        )

        let mediaWS = try openWebSocketTask(
            session: context.session,
            endpoint: context.endpoint,
            path: HostDualWebSocketServer.mediaPath,
            timeoutSeconds: context.timeoutSeconds
        )
        context.lifetime.register(abort: { mediaWS.cancel(with: .normalClosure, reason: nil) })
        defer { mediaWS.cancel(with: .normalClosure, reason: nil) }
        _ = try await bindMediaLane(
            subsession: finalized.mediaSubsession,
            mode: .probe,
            on: mediaWS,
            delegate: context.delegate,
            deadline: context.deadline
        )
        let elapsed = context.startedAt.duration(to: .now)
        let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        return DualWebSocketProbeResult(
            shortAuthenticationString: finalized.controlSession.shortAuthenticationString,
            latencyMs: max(1, ms)
        )
    }

    public func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        let generation = sessionGeneration
        if frame.channel.webSocketLane == .media {
            try await sendSerializedMediaFrame(frame, generation: generation)
            return
        }
        try await enqueueSerializedControlFrame(frame, generation: generation)
    }

    public func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if let revocation = consumePendingRevocationFrame() {
            return revocation
        }
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        if let next = dequeueNextInboundFrame() {
            return next
        }
        guard !Task.isCancelled, controlTask != nil else {
            throw .connectionClosed
        }
        let waiterID = UUID()
        let result: Result<WireFrame, NetworkAdapterError> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if let terminalError = inboundTerminalError {
                    continuation.resume(returning: .failure(terminalError))
                } else if let next = dequeueNextInboundFrame() {
                    continuation.resume(returning: .success(next))
                } else if Task.isCancelled || controlTask == nil {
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

    public func close() async {
        isClosing = true
        sessionGeneration = UUID()
        heartbeatTask?.cancel()
        heartbeatTask = nil
        controlHeartbeat = nil
        controlReaderTask?.cancel()
        mediaReaderTask?.cancel()
        controlWriterTask?.cancel()
        controlReaderTask = nil
        mediaReaderTask = nil
        controlWriterTask = nil
        failPendingControlSends(with: .connectionClosed)
        pendingRevocationFrame = nil
        controlQueue.removeAll()
        mediaQueue.removeAll()
        finishInboundQueue(with: .connectionClosed)
        controlTask?.cancel(with: .normalClosure, reason: nil)
        mediaTask?.cancel(with: .normalClosure, reason: nil)
        controlTask = nil
        mediaTask = nil
        controlTransport = nil
        mediaSendTransport = nil
        mediaReceiveTransport = nil
        let prefetch = activeControlPrefetch
        activeControlPrefetch = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        delegate = nil
        await prefetch?.cancel()
    }
}

extension ClientDualWebSocketTransport {
    enum ConnectMode {
        case pairing(
            ticketID: Data,
            preSharedKey: NoisePreSharedKey,
            clientName: String,
            onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
        )
        case reconnect
    }

    private struct ConnectDeadlines {
        let handshake: ContinuousClock.Instant
        let overall: ContinuousClock.Instant
        let sessionTimeout: TimeInterval

        init(timeoutSeconds: TimeInterval) {
            let clamped = max(0.05, timeoutSeconds)
            let overallDeadline = deadlineFromNow(seconds: clamped)
            let drainReserveSeconds = min(0.15, clamped * 0.25)
            overall = overallDeadline
            handshake = overallDeadline - .nanoseconds(Int64((drainReserveSeconds * 1_000_000_000.0).rounded()))
            sessionTimeout = max(clamped + 0.5, 1.0)
        }
    }

    func establishSession(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        mode: ConnectMode,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> DualWebSocketHandshakeResult {
        await close()
        guard !Task.isCancelled else {
            throw .connectionClosed
        }
        isClosing = false
        let deadlines = ConnectDeadlines(timeoutSeconds: timeoutSeconds)
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let session = makeURLSession(delegate: sessionDelegate, timeoutSeconds: deadlines.sessionTimeout)
        var controlWS: URLSessionWebSocketTask?
        var controlPrefetch: FirstControlReadBox?

        do throws(NetworkAdapterError) {
            let openedControl = try openWebSocketTask(
                session: session,
                endpoint: endpoint,
                path: HostDualWebSocketServer.controlPath,
                timeoutSeconds: deadlines.sessionTimeout
            )
            controlWS = openedControl
            let finalized = try await runControlHandshake(
                on: openedControl,
                hostPublicKey: hostPublicKey,
                mode: mode,
                delegate: sessionDelegate,
                deadline: deadlines.handshake
            )
            let prefetch = FirstControlReadBox(controlSession: finalized.controlSession)
            controlPrefetch = prefetch
            await prefetch.start(on: openedControl, delegate: sessionDelegate)
            let (mediaWS, boundMedia) = try await openAndBindMediaLane(
                endpoint: endpoint,
                session: session,
                delegate: sessionDelegate,
                control: (finalized, prefetch),
                deadlines: (deadlines.handshake, deadlines.overall)
            )
            if let terminal = await prefetch.cachedAuthenticatedTermination() {
                mediaWS.cancel(with: .normalClosure, reason: nil)
                throw terminal
            }
            guard !Task.isCancelled else {
                mediaWS.cancel(with: .normalClosure, reason: nil)
                throw .connectionClosed
            }
            installActiveLanes(
                session: session,
                delegate: sessionDelegate,
                control: (openedControl, finalized.controlSession),
                media: (mediaWS, boundMedia),
                controlPrefetch: prefetch
            )
            return DualWebSocketHandshakeResult(
                shortAuthenticationString: finalized.controlSession.shortAuthenticationString,
                hostPublicKey: finalized.controlSession.remoteStaticPublicKey
            )
        } catch {
            controlWS?.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
            await controlPrefetch?.cancel()
            throw error
        }
    }
}
