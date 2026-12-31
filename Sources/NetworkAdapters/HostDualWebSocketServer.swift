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
    public static let protocolPrologue = Data("vetro-dual-wss-v1".utf8)
    public static let controlPath = "/v1/ws/control"
    public static let mediaPath = "/v1/ws/media"
    public static let authCallbackPath = "/v1/auth/callback"
    public static let allowedAuthCallbackRedirect = "vetro://cf-access-callback"
    public static let defaultLoopbackPort: UInt16 = 41779
    public static let defaultMaxUnauthenticatedConnections = 32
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
    private var startingListeners: [UInt64: NWListener] = [:]
    private var releases = ListenerReleases()
    private var listeningPort: UInt16?
    var isStopped = false
    var listenEpoch: UInt64 = 0
    var serverEpoch: UInt64 = 0
    var nextServerEpoch: UInt64 = 0
    private var stopCount: UInt64 = 0
    private var latestRouteModeGeneration: UInt64 = 0
    var maxUnauthenticatedConnections: Int
    var unauthenticatedConnectionIDs: Set<UUID> = []
    var rejectedUnauthenticatedConnectionCount = 0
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
        probeBindClock: any Clock<Duration> = ContinuousClock(),
        maxUnauthenticatedConnections: Int = HostDualWebSocketServer.defaultMaxUnauthenticatedConnections
    ) {
        self.arbiter = arbiter
        ownsArbiter = false
        self.routeMode = routeMode
        self.clock = clock
        self.mediaBindTimeoutSeconds = max(0.1, mediaBindTimeoutSeconds)
        self.handshakeTimeoutSeconds = max(0.1, handshakeTimeoutSeconds)
        self.probeBindTTL = probeBindTTL > .zero ? probeBindTTL : .milliseconds(50)
        self.probeBindClock = probeBindClock
        self.maxUnauthenticatedConnections = max(1, maxUnauthenticatedConnections)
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
        maxUnauthenticatedConnections: Int = HostDualWebSocketServer.defaultMaxUnauthenticatedConnections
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
        probeBindTTL = .seconds(10)
        probeBindClock = ContinuousClock()
        self.maxUnauthenticatedConnections = max(1, maxUnauthenticatedConnections)
        if case let .quickTunnel(_, startedAt) = routeMode {
            quickTunnelLastActivityUnixSeconds = startedAt
        }
    }

    public var boundPort: UInt16? {
        listeningPort
    }

    public func setRouteMode(_ mode: HostDualWebSocketRouteMode, generation: UInt64? = nil) async {
        if let generation {
            guard generation > latestRouteModeGeneration else {
                return
            }
            latestRouteModeGeneration = generation
        }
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
        try await listen(port: port, startListener: startListenerAndAwaitPort)
    }

    func listen(
        port: UInt16,
        startListener: ListenerStart
    ) async throws(NetworkAdapterError) -> UInt16 {
        let startStopCount = stopCount
        try await arbiter.applyPendingRevokeMarks()
        guard stopCount == startStopCount else {
            throw .connectionClosed
        }
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcpOptions)
        guard let nwPort: NWEndpoint.Port = port == 0 ? .any : NWEndpoint.Port(rawValue: port) else {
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
        startingListeners[startedListenEpoch] = nwListener
        let readyPort: UInt16
        do throws(NetworkAdapterError) {
            readyPort = try await startListener(nwListener, queue)
        } catch {
            discardStartingListener(for: startedListenEpoch)
            throw stopCount == startStopCount ? error : .connectionClosed
        }
        guard stopCount == startStopCount, startedListenEpoch > listenEpoch else {
            discardStartingListener(for: startedListenEpoch)
            throw .connectionClosed
        }
        startingListeners.removeValue(forKey: startedListenEpoch)
        let effectiveEpoch = max(startedListenEpoch, serverEpoch)
        if let listener {
            releases.cancel(listener)
        }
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
        unauthenticatedConnectionIDs.removeAll()
        for openListener in [listener].compactMap(\.self) + startingListeners.values {
            releases.cancel(openListener)
        }
        startingListeners.removeAll()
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
        for stream in activeInFlightStreams + unattachedStreams {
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
        await releases.waitUntilPortsAreFree()
    }
}

private extension HostDualWebSocketServer {
    func discardStartingListener(for listenEpoch: UInt64) {
        if let listener = startingListeners.removeValue(forKey: listenEpoch) {
            releases.cancel(listener)
        }
    }

    func acceptIncomingTCPConnection(_ connection: NWConnection, connectionID: UUID, acceptedListenEpoch: UInt64) {
        guard !isStopped, acceptedListenEpoch == listenEpoch else {
            connection.cancel()
            return
        }
        guard unauthenticatedConnectionIDs.count < maxUnauthenticatedConnections else {
            rejectedUnauthenticatedConnectionCount += 1
            connection.forceCancel()
            return
        }
        unauthenticatedConnectionIDs.insert(connectionID)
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
        unauthenticatedConnectionIDs.remove(connectionID)
        inFlightTasks.removeValue(forKey: connectionID)
    }

    func handleIncomingTCPConnection(
        _ connection: NWConnection,
        connectionID: UUID,
        acceptedListenEpoch: UInt64
    ) async {
        defer { unauthenticatedConnectionIDs.remove(connectionID) }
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
                await stream.sendFinalRawBytesAndClose(
                    WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request")
                )
            } else {
                await stream.close()
            }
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
        let peer: AuthenticatedPeer
        do throws(NetworkAdapterError) {
            let firstBytes = try await runWithTimeout(seconds: handshakeTimeoutSeconds) {
                try await stream.readBinaryMessage(maxBytes: HandshakeClientMessage.maxEncodedBytes)
            }
            guard !isStopped, routeContext.acceptedEpoch == serverEpoch else {
                throw .connectionClosed
            }
            let clientMessage = try HandshakeClientMessage.decode(firstBytes)
            noiseHandshakeAttemptCount += 1
            let hooks = makeMediaRegistrationHooks(for: connectionID)
            peer = try await arbiter.authenticateClientMessage(
                clientMessage,
                routeContext: routeContext,
                on: controlChannel,
                mediaHooks: hooks
            )
            await arbiter.untrackAcceptedChannel(channelID)
        } catch {
            await arbiter.untrackAcceptedChannel(channelID)
            if !isStopped, routeContext.acceptedEpoch == serverEpoch {
                await arbiter.sendUnverifiedRejection(of: error, on: controlChannel)
            }
            await controlChannel.close()
            return
        }
        switch peer {
        case let .session(session):
            unauthenticatedConnectionIDs.remove(connectionID)
            await arbiter.runActiveSessionLoop(session: session, on: controlChannel)
            await cleanupSessionMedia(sessionID: session.sessionID)
        case .wordLine, .answered:
            await controlChannel.close()
        }
    }
}
