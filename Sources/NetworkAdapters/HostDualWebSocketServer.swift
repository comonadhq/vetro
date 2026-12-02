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
    public static let defaultLoopbackPort: UInt16 = 41779
    static let mediaBindTTLSeconds: Int64 = 15
    static let probeBindTTLSeconds: Int64 = 10
    static let maxPendingProbes = 16

    public let arbiter: HostSessionArbiter

    let listenerID = UUID()
    private let ownsArbiter: Bool
    let clock: HostSessionArbiter.Clock
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.host.dualwss")

    private var routeMode: HostDualWebSocketRouteMode
    private var listener: NWListener?
    private var listeningPort: UInt16?
    private var isStopped = false
    private var serverEpoch: UInt64 = 0
    private var nextServerEpoch: UInt64 = 0
    private var connectingConnections: [UUID: NWConnection] = [:]
    var activeMediaChannels: [UUID: DualWebSocketMediaChannel] = [:]
    var pendingMediaBinds: [Data: PendingMediaBind] = [:]
    var pendingProbeBinds: [Data: PendingProbeBind] = [:]
    var mediaWriteInterceptor: DualWebSocketMediaChannel.FrameWriteInterceptor?
    private(set) var noiseHandshakeAttemptCount = 0

    struct PendingMediaBind {
        let sessionID: UUID
        let bindingToken: Data
        let mediaChannel: DualWebSocketMediaChannel
        var mediaTransport: TransportSession
        let expiresAtUnixSeconds: Int64
    }

    struct PendingProbeBind {
        let bindingToken: Data
        var mediaTransport: TransportSession
        let expiresAtUnixSeconds: Int64
    }

    public init(
        arbiter: HostSessionArbiter,
        routeMode: HostDualWebSocketRouteMode = .namedTunnel(accessValidator: nil),
        clock: @escaping HostSessionArbiter.Clock = { Int64(Date().timeIntervalSince1970) }
    ) {
        self.arbiter = arbiter
        ownsArbiter = false
        self.routeMode = routeMode
        self.clock = clock
    }

    public init(
        hostStaticKey: NoisePrivateKey,
        peerStore: any PeerStore,
        routeMode: HostDualWebSocketRouteMode = .namedTunnel(accessValidator: nil),
        pairingRegistry: PairingRegistry = PairingRegistry(),
        defaultInputEnabled: Bool = true,
        clock: @escaping HostSessionArbiter.Clock = { Int64(Date().timeIntervalSince1970) },
        manualSASVerifier: @escaping HostSessionArbiter.ManualSASVerifier = { _ in false },
        quickTunnelApprovalVerifier: @escaping HostSessionArbiter.QuickTunnelApprovalVerifier = { _ in false }
    ) {
        arbiter = HostSessionArbiter(
            hostStaticKey: hostStaticKey,
            peerStore: peerStore,
            pairingRegistry: pairingRegistry,
            defaultInputEnabled: defaultInputEnabled,
            clock: clock,
            manualSASVerifier: manualSASVerifier,
            quickTunnelApprovalVerifier: quickTunnelApprovalVerifier
        )
        ownsArbiter = true
        self.routeMode = routeMode
        self.clock = clock
    }

    public var boundPort: UInt16? {
        listeningPort
    }

    public func setRouteMode(_ mode: HostDualWebSocketRouteMode) async {
        routeMode = mode
        if case let .quickTunnel(policyGuard, startedAt) = mode {
            let isStillActive = (try? policyGuard.validateActive(
                startedAtUnixSeconds: startedAt,
                nowUnixSeconds: clock()
            )) != nil
            if !isStillActive {
                await arbiter.disconnectSessions(forTransportKind: .cloudflareQuickTunnel)
            }
        }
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

    func setMediaWriteInterceptor(_ interceptor: DualWebSocketMediaChannel.FrameWriteInterceptor?) {
        mediaWriteInterceptor = interceptor
    }

    public func listen(port: UInt16 = 0) async throws(NetworkAdapterError) -> UInt16 {
        let parameters = NWParameters.tcp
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
        let listenEpoch = nextServerEpoch
        nwListener.newConnectionHandler = { [weak self] connection in
            Task {
                await self?.handleIncomingTCPConnection(connection, acceptedEpoch: listenEpoch)
            }
        }
        let readyPort = try await startListenerAndAwaitPort(nwListener, queue: queue)
        listener?.cancel()
        listener = nwListener
        listeningPort = readyPort
        serverEpoch = listenEpoch
        isStopped = false
        await arbiter.registerListenerEpoch(listenEpoch, for: listenerID)
        return readyPort
    }

    public func stop() async {
        isStopped = true
        nextServerEpoch &+= 1
        serverEpoch = nextServerEpoch
        listener?.cancel()
        listener = nil
        listeningPort = nil
        let pendingConnections = Array(connectingConnections.values)
        connectingConnections.removeAll()
        pendingMediaBinds.removeAll()
        pendingProbeBinds.removeAll()
        let mediaChannels = Array(activeMediaChannels.values)
        activeMediaChannels.removeAll()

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
    func handleIncomingTCPConnection(_ connection: NWConnection, acceptedEpoch: UInt64) async {
        guard !isStopped, acceptedEpoch == serverEpoch else {
            connection.cancel()
            return
        }
        let connectionID = UUID()
        connectingConnections[connectionID] = connection
        do {
            try await waitUntilConnectionReady(connection, queue: queue)
        } catch {
            connectingConnections.removeValue(forKey: connectionID)
            connection.cancel()
            return
        }
        connectingConnections.removeValue(forKey: connectionID)
        guard !isStopped, acceptedEpoch == serverEpoch else {
            connection.cancel()
            return
        }

        let stream = LoopbackWebSocketStream(connection: connection, queue: queue)
        let request: WebSocketHTTPRequest
        do throws(NetworkAdapterError) {
            request = try await stream.readHTTPUpgradeRequest()
        } catch {
            try? await stream.sendRawBytes(WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request"))
            await stream.close()
            return
        }
        guard request.path == Self.controlPath || request.path == Self.mediaPath else {
            try? await stream.sendRawBytes(WebSocketHTTPCodec.errorResponse(statusCode: 404, reason: "Not Found"))
            await stream.close()
            return
        }
        let routeContext: PeerRouteContext
        do throws(NetworkAdapterError) {
            routeContext = try await authorizeUpgrade(headers: request.headers, acceptedEpoch: acceptedEpoch)
        } catch {
            await sendUpgradeRejection(error, on: stream)
            await stream.close()
            return
        }
        guard let wsKey = request.webSocketKey else {
            try? await stream.sendRawBytes(WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request"))
            await stream.close()
            return
        }
        do throws(NetworkAdapterError) {
            try await stream.sendRawBytes(WebSocketHTTPCodec.acceptResponse(forKey: wsKey))
        } catch {
            await stream.close()
            return
        }

        if request.path == Self.controlPath {
            await handleControlWebSocket(stream: stream, routeContext: routeContext)
        } else {
            await handleMediaWebSocket(stream: stream)
        }
    }

    func authorizeUpgrade(
        headers: [String: String],
        acceptedEpoch: UInt64
    ) async throws(NetworkAdapterError) -> PeerRouteContext {
        switch routeMode {
        case let .namedTunnel(accessValidator):
            if let accessValidator {
                _ = try await accessValidator.validate(headers: headers)
            }
            return PeerRouteContext(
                listenerID: listenerID,
                acceptedEpoch: acceptedEpoch,
                transportKind: .cloudflareNamedTunnel,
                remoteAddress: nil,
                tailscalePeerIdentity: nil,
                tailscaleLocalAPIGeneration: nil,
                requiresQuickTunnelApproval: false
            )
        case let .quickTunnel(policyGuard, startedAt):
            do throws(AccessPolicyError) {
                try policyGuard.validateActive(startedAtUnixSeconds: startedAt, nowUnixSeconds: clock())
            } catch .quickTunnelDisabled {
                throw .quickTunnelDisabled
            } catch {
                throw .quickTunnelExpired
            }
            return PeerRouteContext(
                listenerID: listenerID,
                acceptedEpoch: acceptedEpoch,
                transportKind: .cloudflareQuickTunnel,
                remoteAddress: nil,
                tailscalePeerIdentity: nil,
                tailscaleLocalAPIGeneration: nil,
                requiresQuickTunnelApproval: policyGuard.requiresHostApproval
            )
        }
    }

    func sendUpgradeRejection(_ error: NetworkAdapterError, on stream: LoopbackWebSocketStream) async {
        let response: Data = switch error {
        case let .cloudflareAccessUnauthorized(reason):
            WebSocketHTTPCodec.errorResponse(statusCode: 401, reason: "Unauthorized", body: reason)
        case let .cloudflareAccessForbidden(reason):
            WebSocketHTTPCodec.errorResponse(statusCode: 403, reason: "Forbidden", body: reason)
        case let .cloudflareJWKSUnavailable(reason):
            WebSocketHTTPCodec.errorResponse(statusCode: 503, reason: "Service Unavailable", body: reason)
        case .quickTunnelDisabled, .quickTunnelExpired:
            WebSocketHTTPCodec.errorResponse(
                statusCode: 503,
                reason: "Service Unavailable",
                body: "Quick Tunnel unavailable"
            )
        default:
            WebSocketHTTPCodec.errorResponse(statusCode: 403, reason: "Forbidden")
        }
        try? await stream.sendRawBytes(response)
    }

    func handleControlWebSocket(stream: LoopbackWebSocketStream, routeContext: PeerRouteContext) async {
        let controlChannel = DualWebSocketControlChannel(stream: stream)
        let channelID = await arbiter.trackAcceptedChannel(controlChannel, listenerID: listenerID)
        let session: AuthenticatedPeerSession?
        do throws(NetworkAdapterError) {
            let firstBytes = try await stream.readBinaryMessage()
            let clientMessage = try HandshakeClientMessage.decode(firstBytes)
            noiseHandshakeAttemptCount += 1
            let hooks = MediaRegistrationHooks(
                sessionRegistrar: { [weak self] sessionID, transport throws(NetworkAdapterError) in
                    guard let self else {
                        throw .connectionClosed
                    }
                    return try await self.registerMediaSubsession(sessionID: sessionID, controlTransport: transport)
                },
                probeRegistrar: { [weak self] transport throws(NetworkAdapterError) in
                    guard let self else {
                        throw .connectionClosed
                    }
                    try await self.registerProbeSubsession(controlTransport: transport)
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
