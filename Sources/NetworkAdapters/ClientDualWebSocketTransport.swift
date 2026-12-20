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
        case .localNetwork, .tailnet:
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

    public var isLoopback: Bool {
        let host = baseURL.host?.lowercased() ?? ""
        return host == "127.0.0.1" || host == "::1" || host == "localhost"
    }

    func url(forPath path: String) throws(NetworkAdapterError) -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw .connectionFailed("malformed Dual-WSS base URL")
        }
        let scheme = components.scheme?.lowercased() ?? ""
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

    struct PendingHandshake {
        let generation: UUID
        let session: URLSession
        let delegate: DualWebSocketSessionDelegate
        var controlTask: URLSessionWebSocketTask?
        var mediaTask: URLSessionWebSocketTask?
        var controlPrefetch: FirstControlReadBox?
        var inProvisionalSASCallback = false
        var cleanupWaiters: [CheckedContinuation<Void, Never>] = []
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
    var inboundMediaQueues = MediaLaneQueues()
    var outboundMediaQueues = MediaLaneQueues()
    var pendingRevocationFrame: WireFrame?
    var inboundWaiters: [InboundWaiter] = []
    var inboundTerminalError: NetworkAdapterError?
    var controlReaderTask: Task<Void, Never>?
    var mediaReaderTask: Task<Void, Never>?
    var controlWriterTask: Task<Void, Never>?
    var mediaWriterTask: Task<Void, Never>?
    var activeControlPrefetch: FirstControlReadBox?
    var controlSendQueue: [QueuedControlSend] = []
    var controlSendWaiter: CheckedContinuation<Void, Never>?
    var outboundMediaWaiter: CheckedContinuation<Void, Never>?
    var outboundBulkWaiters: [CheckedContinuation<Result<Void, NetworkAdapterError>, Never>] = []
    var inboundBulkWaiters: [CheckedContinuation<Bool, Never>] = []
    var heartbeatTask: Task<Void, Never>?
    var controlHeartbeat: ControlHeartbeat?
    var isClosing = false
    var activeDialGeneration: UUID?
    var pendingHandshake: PendingHandshake?
    var dropOutboundHeartbeatPongs = false
    var openedControlSocketCountForTesting = 0
    var openedMediaSocketCountForTesting = 0
    var beforeMediaOpenHookForTesting: (@Sendable () async -> Void)?
    var controlWriteInterceptor: (
        @Sendable (
            Data,
            @escaping @Sendable () async throws(NetworkAdapterError) -> Void
        ) async throws(NetworkAdapterError) -> Void
    )?

    public var droppedInboundMediaFrameCount: UInt64 {
        inboundMediaQueues.snapshot.totalDroppedFrames
    }

    var hasOpenLanes: Bool {
        controlTask != nil || mediaTask != nil || urlSession != nil || pendingHandshake != nil
    }

    var queuedMediaFrameCount: Int {
        inboundMediaQueues.snapshot.totalPendingFrames
    }

    var queuedControlFrameCount: Int {
        controlQueue.count
    }

    var inboundWaiterCount: Int {
        inboundWaiters.count
    }

    var pendingCleanupWaiterCountForTesting: Int {
        pendingHandshake?.cleanupWaiters.count ?? 0
    }

    public init(
        clientStaticKey: NoisePrivateKey,
        maxPendingMediaFrames: Int = defaultMaxPendingMediaFrames,
        heartbeatPolicy: ControlHeartbeatPolicy = .default
    ) {
        self.clientStaticKey = clientStaticKey
        self.maxPendingMediaFrames = max(1, maxPendingMediaFrames)
        inboundMediaQueues = MediaLaneQueues(videoPolicy: .boundedFIFO(maxFrames: max(1, maxPendingMediaFrames)))
        self.heartbeatPolicy = heartbeatPolicy
    }

    func setDropOutboundHeartbeatPongsForTesting(_ drop: Bool) {
        dropOutboundHeartbeatPongs = drop
    }

    func setBeforeMediaOpenHookForTesting(_ hook: (@Sendable () async -> Void)?) {
        beforeMediaOpenHookForTesting = hook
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
        clientName: String = "Vetro",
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

    public func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        let generation = sessionGeneration
        if frame.channel.webSocketLane == .media {
            try await enqueueOutboundMediaFrame(frame, generation: generation)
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
        activeDialGeneration = nil
        await closeInternal()
    }

    private func closeInternal() async {
        isClosing = true
        sessionGeneration = UUID()
        heartbeatTask?.cancel()
        heartbeatTask = nil
        controlHeartbeat = nil
        controlReaderTask?.cancel()
        mediaReaderTask?.cancel()
        controlWriterTask?.cancel()
        mediaWriterTask?.cancel()
        controlReaderTask = nil
        mediaReaderTask = nil
        controlWriterTask = nil
        mediaWriterTask = nil
        failPendingControlSends(with: .connectionClosed)
        stopMediaLaneState(cause: .connectionClosed)
        pendingRevocationFrame = nil
        controlQueue.removeAll()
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
        let pending = pendingHandshake
        pending?.controlTask?.cancel(with: .normalClosure, reason: nil)
        pending?.mediaTask?.cancel(with: .normalClosure, reason: nil)
        pending?.session.invalidateAndCancel()
        let pendingPrefetch = pending?.controlPrefetch
        let inProvisionalSAS = pending?.inProvisionalSASCallback ?? false
        if inProvisionalSAS, let pendingGeneration = pending?.generation {
            finishPendingHandshake(generation: pendingGeneration)
        }
        await prefetch?.cancel()
        await pendingPrefetch?.cancel()
        if !inProvisionalSAS, let pendingGeneration = pending?.generation {
            await waitForPendingHandshakeCleanup(generation: pendingGeneration)
        }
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

    struct ConnectDeadlines {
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

    struct MediaLaneHandshakeRequest {
        let endpoint: DualWebSocketEndpoint
        let session: URLSession
        let delegate: DualWebSocketSessionDelegate
        let finalized: FinalizedDualWebSocketSession
        let prefetch: FirstControlReadBox
        let handshakeDeadline: ContinuousClock.Instant
        let overallDeadline: ContinuousClock.Instant
        let generation: UUID
    }

    struct EstablishedHandshakeRequest {
        let endpoint: DualWebSocketEndpoint
        let hostPublicKey: NoisePublicKey
        let mode: ConnectMode
        let session: URLSession
        let delegate: DualWebSocketSessionDelegate
        let deadlines: ConnectDeadlines
        let generation: UUID
    }

    func establishSession(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        mode: ConnectMode,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> DualWebSocketHandshakeResult {
        guard !Task.isCancelled else {
            throw .connectionClosed
        }
        let handshakeGeneration = UUID()
        activeDialGeneration = handshakeGeneration
        await closeInternal()
        guard activeDialGeneration == handshakeGeneration, !Task.isCancelled else {
            throw .connectionClosed
        }
        sessionGeneration = handshakeGeneration
        isClosing = false
        let deadlines = ConnectDeadlines(timeoutSeconds: timeoutSeconds)
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let session = makeURLSession(
            delegate: sessionDelegate,
            timeoutSeconds: deadlines.sessionTimeout,
            isLoopback: endpoint.isLoopback
        )
        pendingHandshake = PendingHandshake(
            generation: handshakeGeneration,
            session: session,
            delegate: sessionDelegate
        )
        let request = EstablishedHandshakeRequest(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            mode: mode,
            session: session,
            delegate: sessionDelegate,
            deadlines: deadlines,
            generation: handshakeGeneration
        )
        do throws(NetworkAdapterError) {
            return try await runEstablishedHandshake(request)
        } catch {
            await cleanupFailedHandshake(generation: handshakeGeneration, session: session)
            throw error
        }
    }

    private func runEstablishedHandshake(
        _ request: EstablishedHandshakeRequest
    ) async throws(NetworkAdapterError) -> DualWebSocketHandshakeResult {
        openedControlSocketCountForTesting += 1
        let openedControl = try openWebSocketTask(
            session: request.session,
            endpoint: request.endpoint,
            path: HostDualWebSocketServer.controlPath,
            timeoutSeconds: request.deadlines.sessionTimeout
        )
        setPendingHandshakeControlTask(openedControl, generation: request.generation)
        let finalized = try await runControlHandshake(on: openedControl, request: request)
        try ensureHandshakeCurrent(request.generation)
        let prefetch = FirstControlReadBox(controlSession: finalized.controlSession)
        setPendingHandshakeControlPrefetch(prefetch, generation: request.generation)
        await prefetch.start(on: openedControl, delegate: request.delegate)
        if let hook = beforeMediaOpenHookForTesting {
            await hook()
        }
        try ensureHandshakeCurrent(request.generation)
        let mediaRequest = MediaLaneHandshakeRequest(
            endpoint: request.endpoint,
            session: request.session,
            delegate: request.delegate,
            finalized: finalized,
            prefetch: prefetch,
            handshakeDeadline: request.deadlines.handshake,
            overallDeadline: request.deadlines.overall,
            generation: request.generation
        )
        let (mediaWS, boundMedia) = try await openAndBindMediaLane(mediaRequest)
        if let terminal = await prefetch.cachedAuthenticatedTermination() {
            mediaWS.cancel(with: .normalClosure, reason: nil)
            throw terminal
        }
        guard isHandshakeCurrent(request.generation) else {
            mediaWS.cancel(with: .normalClosure, reason: nil)
            throw .connectionClosed
        }
        finishPendingHandshake(generation: request.generation)
        installActiveLanes(
            generation: request.generation,
            session: request.session,
            delegate: request.delegate,
            control: (openedControl, finalized.controlSession),
            media: (mediaWS, boundMedia),
            controlPrefetch: prefetch
        )
        return DualWebSocketHandshakeResult(
            shortAuthenticationString: finalized.controlSession.shortAuthenticationString,
            hostPublicKey: finalized.controlSession.remoteStaticPublicKey
        )
    }
}
