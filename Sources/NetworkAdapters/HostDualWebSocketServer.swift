import CoreProtocol
import CryptoNoise
import Foundation
import Network
import TransportCore

public enum HostDualWebSocketRouteMode: Sendable {
    case namedTunnel(accessValidator: CloudflareAccessJWKSValidator?)
    case quickTunnel(guard: QuickTunnelGuard, startedAtUnixSeconds: Int64)
}

public actor HostDualWebSocketServer {
    public static let controlPath = "/v1/ws/control"
    public static let mediaPath = "/v1/ws/media"
    public static let authCallbackPath = "/v1/auth/callback"
    public static let allowedAuthCallbackRedirect = "vetro://cf-access-callback"
    public static let defaultLoopbackPort: UInt16 = 41779
    static let mediaBindTTLSeconds: Int64 = 15
    static let probeBindTTLSeconds: Int64 = 10
    static let maxPendingProbes = 16

    public let arbiter: HostSessionArbiter

    let listenerID = UUID()
    private let ownsArbiter: Bool
    let clock: HostSessionArbiter.Clock
    let mediaBindTimeoutSeconds: TimeInterval
    let handshakeTimeoutSeconds: TimeInterval
    let probeBindTTL: Duration
    let probeBindClock: any Clock<Duration>
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.host.dualwss")

    var routeMode: HostDualWebSocketRouteMode
    private var listener: NWListener?
    private var listeningPort: UInt16?
    private var isStopped = false
    private var listenEpoch: UInt64 = 0
    var serverEpoch: UInt64 = 0
    var nextServerEpoch: UInt64 = 0
    private var stopCount: UInt64 = 0
    private var latestRouteModeGeneration: UInt64 = 0
    private var connectingConnections: [UUID: NWConnection] = [:]
    var inFlightStreams: [UUID: LoopbackWebSocketStream] = [:]
    private var inFlightTasks: [UUID: Task<Void, Never>] = [:]
    var activeMediaChannels: [UUID: DualWebSocketMediaChannel] = [:]
    var pendingMediaBinds: [Data: PendingMediaBind] = [:]
    var pendingProbeBinds: [Data: PendingProbeBind] = [:]
    var boundMediaAttachments: [UUID: BoundMediaAttachment] = [:]
    public typealias QuickTunnelExpiryProvider = @Sendable () async -> Int64?

    var mediaWriteInterceptor: DualWebSocketMediaChannel.FrameWriteInterceptor?
    var mediaRegistrationHook: (@Sendable () async -> Void)?
    var mediaReadySendHook: (@Sendable () async throws(NetworkAdapterError) -> Void)?
    var streamTrackedHook: (@Sendable (UUID) -> Void)?
    var policyInvalidationHook: (@Sendable () async -> Void)?
    var quickTunnelLastActivityUnixSeconds: Int64?
    var quickTunnelExpiryProvider: QuickTunnelExpiryProvider?
    private(set) var noiseHandshakeAttemptCount = 0

    struct BoundMediaAttachment {
        let bindID: Data
        let stream: LoopbackWebSocketStream
        var boundTransport: TransportSession
    }

    struct PendingMediaBind {
        let sessionID: UUID
        let bindingToken: Data
        let mediaChannel: DualWebSocketMediaChannel
        var mediaTransport: TransportSession
        let expiresAtUnixSeconds: Int64
        var bindWaiter: CheckedContinuation<Result<Void, NetworkAdapterError>, Never>?
    }

    struct PendingProbeBind {
        let bindingToken: Data
        var mediaTransport: TransportSession
        let expiresAtUnixSeconds: Int64
        let deadline: ProbeBindDeadline
        let cleanupTask: Task<Void, Never>
    }

    public init(
        arbiter: HostSessionArbiter,
        routeMode: HostDualWebSocketRouteMode = .namedTunnel(accessValidator: nil),
        clock: @escaping HostSessionArbiter.Clock = { Int64(Date().timeIntervalSince1970) },
        mediaBindTimeoutSeconds: TimeInterval = 10.0,
        handshakeTimeoutSeconds: TimeInterval = 10.0,
        probeBindTTL: Duration = .seconds(10),
        probeBindClock: any Clock<Duration> = ContinuousClock()
    ) {
        self.arbiter = arbiter
        ownsArbiter = false
        self.routeMode = routeMode
        self.clock = clock
        self.mediaBindTimeoutSeconds = max(0.1, mediaBindTimeoutSeconds)
        self.handshakeTimeoutSeconds = max(0.1, handshakeTimeoutSeconds)
        self.probeBindTTL = probeBindTTL > .zero ? probeBindTTL : .milliseconds(50)
        self.probeBindClock = probeBindClock
        if case let .quickTunnel(_, startedAt) = routeMode {
            quickTunnelLastActivityUnixSeconds = startedAt
        }
    }

    public init(
        hostStaticKey: NoisePrivateKey,
        peerStore: any PeerStore,
        revokeMarkStore: any RevokeMarkStore = InMemoryRevokeMarkStore(),
        routeMode: HostDualWebSocketRouteMode = .namedTunnel(accessValidator: nil),
        pairingRegistry: PairingRegistry = PairingRegistry(),
        defaultInputEnabled: Bool = true,
        clock: @escaping HostSessionArbiter.Clock = { Int64(Date().timeIntervalSince1970) },
        manualSASVerifier: @escaping HostSessionArbiter.ManualSASVerifier = { _ in false },
        quickTunnelApprovalVerifier: @escaping HostSessionArbiter.QuickTunnelApprovalVerifier = { _ in false },
        mediaBindTimeoutSeconds: TimeInterval = 10.0,
        handshakeTimeoutSeconds: TimeInterval = 10.0,
        probeBindTTL: Duration = .seconds(10)
    ) {
        arbiter = HostSessionArbiter(
            hostStaticKey: hostStaticKey,
            peerStore: peerStore,
            revokeMarkStore: revokeMarkStore,
            pairingRegistry: pairingRegistry,
            defaultInputEnabled: defaultInputEnabled,
            clock: clock,
            manualSASVerifier: manualSASVerifier,
            quickTunnelApprovalVerifier: quickTunnelApprovalVerifier
        )
        ownsArbiter = true
        self.routeMode = routeMode
        self.clock = clock
        self.mediaBindTimeoutSeconds = max(0.1, mediaBindTimeoutSeconds)
        self.handshakeTimeoutSeconds = max(0.1, handshakeTimeoutSeconds)
        self.probeBindTTL = probeBindTTL > .zero ? probeBindTTL : .milliseconds(50)
        probeBindClock = ContinuousClock()
        if case let .quickTunnel(_, startedAt) = routeMode {
            quickTunnelLastActivityUnixSeconds = startedAt
        }
    }

    public var boundPort: UInt16? {
        listeningPort
    }

    public func setRouteMode(_ mode: HostDualWebSocketRouteMode, generation: UInt64? = nil) async {
        if let generation, generation <= latestRouteModeGeneration { return }
        if let generation { latestRouteModeGeneration = generation }
        let shouldInvalidate = shouldInvalidateForRouteModeTransition(from: routeMode, to: mode)
        routeMode = mode
        switch mode {
        case let .quickTunnel(_, startedAt):
            quickTunnelLastActivityUnixSeconds = startedAt
        case .namedTunnel:
            quickTunnelLastActivityUnixSeconds = nil
        }
        if shouldInvalidate {
            await invalidateForPolicyChange()
        }
    }

    public func recordQuickTunnelActivity() {
        guard case let .quickTunnel(_, startedAt) = routeMode else {
            return
        }
        let baseline = quickTunnelLastActivityUnixSeconds ?? startedAt
        quickTunnelLastActivityUnixSeconds = max(baseline, clock())
    }

    public func setQuickTunnelExpiryProvider(_ provider: QuickTunnelExpiryProvider?) {
        quickTunnelExpiryProvider = provider
    }

    public func droppedMediaFrameCount(forSession sessionID: UUID? = nil) async -> UInt64 {
        if let sessionID, let channel = activeMediaChannels[sessionID] {
            return await channel.droppedFrameCount
        }
        var total: UInt64 = 0
        for channel in activeMediaChannels.values {
            total &+= await channel.droppedFrameCount
        }
        return total
    }

    public func listen(port: UInt16 = 0) async throws(NetworkAdapterError) -> UInt16 {
        let startStopCount = stopCount
        try await arbiter.applyPendingRevokeMarks()
        guard stopCount == startStopCount else {
            throw .connectionClosed
        }
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcpOptions)
        let nwPort: NWEndpoint.Port
        if port == 0 {
            nwPort = .any
        } else if let validPort = NWEndpoint.Port(rawValue: port) {
            nwPort = validPort
        } else {
            throw .listenerFailed("invalid loopback port \(port)")
        }
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        let nwListener: NWListener
        do {
            nwListener = try NWListener(using: parameters)
        } catch {
            throw .listenerFailed("failed to create loopback Dual-WSS listener: \(error)")
        }

        nextServerEpoch &+= 1
        let startedListenEpoch = nextServerEpoch
        nwListener.newConnectionHandler = { [weak self] connection in
            let connectionID = UUID()
            Task {
                await self?.acceptIncomingTCPConnection(
                    connection,
                    connectionID: connectionID,
                    acceptedListenEpoch: startedListenEpoch
                )
            }
        }
        let readyPort = try await startListenerAndAwaitPort(nwListener, queue: queue)
        guard stopCount == startStopCount, startedListenEpoch > listenEpoch else {
            nwListener.cancel()
            throw .connectionClosed
        }
        let effectiveEpoch = max(startedListenEpoch, serverEpoch)
        listener?.cancel()
        listener = nwListener
        listeningPort = readyPort
        listenEpoch = startedListenEpoch
        serverEpoch = effectiveEpoch
        isStopped = false
        await arbiter.registerListenerEpoch(effectiveEpoch, for: listenerID)
        return readyPort
    }

    public func stop() async {
        stopCount &+= 1
        isStopped = true
        nextServerEpoch &+= 1
        listenEpoch = nextServerEpoch
        serverEpoch = nextServerEpoch
        listener?.cancel()
        listener = nil
        listeningPort = nil
        let pendingTasks = Array(inFlightTasks.values)
        inFlightTasks.removeAll()
        let pendingConnections = Array(connectingConnections.values)
        connectingConnections.removeAll()
        let activeInFlightStreams = Array(inFlightStreams.values)
        inFlightStreams.removeAll()
        let pendingBinds = Array(pendingMediaBinds.values)
        pendingMediaBinds.removeAll()
        let probeBinds = Array(pendingProbeBinds.values)
        pendingProbeBinds.removeAll()
        let unattachedStreams = Array(boundMediaAttachments.values.map(\.stream))
        boundMediaAttachments.removeAll()
        let mediaChannels = Array(activeMediaChannels.values)
        activeMediaChannels.removeAll()

        for probe in probeBinds {
            probe.cleanupTask.cancel()
        }
        for task in pendingTasks {
            task.cancel()
        }
        for bind in pendingBinds {
            bind.bindWaiter?.resume(returning: .failure(.connectionClosed))
        }
        for stream in activeInFlightStreams {
            await stream.close()
        }
        for stream in unattachedStreams {
            await stream.close()
        }
        for connection in pendingConnections {
            connection.cancel()
        }
        for mediaChannel in mediaChannels {
            await mediaChannel.closeMedia()
        }
        if ownsArbiter {
            await arbiter.stopAll()
        } else {
            await arbiter.invalidateListener(listenerID)
        }
    }
}

private extension HostDualWebSocketServer {
    func acceptIncomingTCPConnection(_ connection: NWConnection, connectionID: UUID, acceptedListenEpoch: UInt64) {
        guard !isStopped, acceptedListenEpoch == listenEpoch else {
            connection.cancel()
            return
        }
        inFlightTasks[connectionID] = Task {
            await self.handleIncomingTCPConnection(
                connection,
                connectionID: connectionID,
                acceptedListenEpoch: acceptedListenEpoch
            )
            self.finishInFlightTask(connectionID)
        }
    }

    func finishInFlightTask(_ connectionID: UUID) {
        inFlightTasks.removeValue(forKey: connectionID)
    }

    func handleIncomingTCPConnection(
        _ connection: NWConnection,
        connectionID: UUID,
        acceptedListenEpoch: UInt64
    ) async {
        guard !isStopped, acceptedListenEpoch == listenEpoch else {
            connection.cancel()
            return
        }
        connectingConnections[connectionID] = connection
        let readyQueue = queue
        do {
            try await runWithTimeout(seconds: handshakeTimeoutSeconds) {
                try await waitUntilConnectionReady(connection, queue: readyQueue)
            }
        } catch {
            connectingConnections.removeValue(forKey: connectionID)
            connection.cancel()
            return
        }
        let stream = LoopbackWebSocketStream(connection: connection, queue: queue)
        inFlightStreams[connectionID] = stream
        streamTrackedHook?(connectionID)
        connectingConnections.removeValue(forKey: connectionID)
        guard !isStopped, acceptedListenEpoch == listenEpoch else {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }

        let request: WebSocketHTTPRequest
        do throws(NetworkAdapterError) {
            request = try await runWithTimeout(seconds: handshakeTimeoutSeconds) {
                try await stream.readHTTPRequest()
            }
        } catch {
            inFlightStreams.removeValue(forKey: connectionID)
            if !isStopped, error != .requestTimedOut, error != .connectionClosed {
                try? await stream.sendRawBytes(WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request"))
            }
            await stream.close()
            return
        }
        if request.path == Self.authCallbackPath {
            await handleAuthCallbackRequest(request, on: stream, connectionID: connectionID)
            return
        }
        await completeWebSocketUpgrade(
            request: request,
            on: stream,
            connectionID: connectionID,
            acceptedListenEpoch: acceptedListenEpoch
        )
    }

    func completeWebSocketUpgrade(
        request: WebSocketHTTPRequest,
        on stream: LoopbackWebSocketStream,
        connectionID: UUID,
        acceptedListenEpoch: UInt64
    ) async {
        guard request.path == Self.controlPath || request.path == Self.mediaPath else {
            try? await stream.sendRawBytes(WebSocketHTTPCodec.errorResponse(statusCode: 404, reason: "Not Found"))
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }
        do throws(NetworkAdapterError) {
            try WebSocketHTTPCodec.validateUpgradeHeaders(request.headers)
        } catch {
            try? await stream.sendRawBytes(WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request"))
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }
        let authEpoch = serverEpoch
        let routeContext: PeerRouteContext
        do throws(NetworkAdapterError) {
            routeContext = try await authorizeUpgrade(headers: request.headers, acceptedEpoch: authEpoch)
        } catch {
            await sendUpgradeRejection(error, on: stream)
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }
        guard !isStopped, acceptedListenEpoch == listenEpoch, authEpoch == serverEpoch else {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }
        guard let wsKey = request.webSocketKey else {
            try? await stream.sendRawBytes(WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request"))
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }
        do throws(NetworkAdapterError) {
            let acceptBytes = WebSocketHTTPCodec.acceptResponse(forKey: wsKey)
            try await runWithTimeout(seconds: handshakeTimeoutSeconds) {
                try await stream.sendRawBytes(acceptBytes)
            }
        } catch {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }
        guard !isStopped, acceptedListenEpoch == listenEpoch, authEpoch == serverEpoch else {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }

        if request.path == Self.controlPath {
            await handleControlWebSocket(stream: stream, connectionID: connectionID, routeContext: routeContext)
        } else {
            await handleMediaWebSocket(stream: stream, connectionID: connectionID)
        }
    }
}

extension HostDualWebSocketServer {
    var hasActiveListener: Bool {
        listener != nil && !isStopped
    }

    func handleControlWebSocket(
        stream: LoopbackWebSocketStream,
        connectionID: UUID,
        routeContext: PeerRouteContext
    ) async {
        let controlChannel = DualWebSocketControlChannel(stream: stream)
        let channelID = await arbiter.trackAcceptedChannel(
            controlChannel,
            listenerID: listenerID,
            serverEpoch: routeContext.acceptedEpoch
        )
        inFlightStreams.removeValue(forKey: connectionID)
        guard !isStopped, routeContext.acceptedEpoch == serverEpoch else {
            await arbiter.untrackAcceptedChannel(channelID)
            await controlChannel.close()
            return
        }
        let session: AuthenticatedPeerSession?
        do throws(NetworkAdapterError) {
            let firstBytes = try await runWithTimeout(seconds: handshakeTimeoutSeconds) {
                try await stream.readBinaryMessage()
            }
            guard !isStopped, routeContext.acceptedEpoch == serverEpoch else {
                throw .connectionClosed
            }
            let clientMessage = try HandshakeClientMessage.decode(firstBytes)
            noiseHandshakeAttemptCount += 1
            let hooks = MediaRegistrationHooks(
                sessionRegistrar: { [weak self] sessionID, subsession throws(NetworkAdapterError) in
                    guard let self else {
                        throw .connectionClosed
                    }
                    return await self.registerMediaSubsession(sessionID: sessionID, subsession: subsession)
                },
                probeRegistrar: { [weak self] subsession throws(NetworkAdapterError) in
                    guard let self else {
                        throw .connectionClosed
                    }
                    await self.registerProbeSubsession(subsession: subsession)
                }
            )
            session = try await arbiter.authenticateClientMessage(
                clientMessage,
                routeContext: routeContext,
                on: controlChannel,
                mediaHooks: hooks
            )
            await arbiter.untrackAcceptedChannel(channelID)
        } catch {
            await arbiter.untrackAcceptedChannel(channelID)
            if !isStopped, routeContext.acceptedEpoch == serverEpoch,
               let rejectionData = try? HandshakeServerResponse.rejected(error.rejectionCode).encode() {
                try? await controlChannel.sendHandshakeBytes(rejectionData)
            }
            await controlChannel.close()
            return
        }
        guard let session else {
            await controlChannel.close()
            return
        }
        await arbiter.runActiveSessionLoop(session: session, on: controlChannel)
        await cleanupSessionMedia(sessionID: session.sessionID)
    }
}
