import CoreProtocol
import CryptoNoise
import Foundation
import Network
import TransportCore

public struct HostQuicConfiguration: Sendable {
    public static let alpn = "vetro-v1"
    public static let protocolPrologue = Data("vetro-quic-v1".utf8)
    public static let defaultMaxUnauthenticatedConnections = 32

    public let hostName: String
    public let defaultInputEnabled: Bool
    public let enableBonjour: Bool
    public let handshakeTimeoutSeconds: TimeInterval
    public let maxUnauthenticatedConnections: Int

    public init(
        hostName: String = "Vetro for Mac",
        defaultInputEnabled: Bool = true,
        enableBonjour: Bool = false,
        handshakeTimeoutSeconds: TimeInterval = 5.0,
        maxUnauthenticatedConnections: Int = HostQuicConfiguration.defaultMaxUnauthenticatedConnections
    ) {
        self.hostName = hostName
        self.defaultInputEnabled = defaultInputEnabled
        self.enableBonjour = enableBonjour
        self.handshakeTimeoutSeconds = max(0.05, handshakeTimeoutSeconds)
        self.maxUnauthenticatedConnections = max(1, maxUnauthenticatedConnections)
    }
}

public actor HostQuicServer {
    public typealias Clock = HostSessionArbiter.Clock
    public typealias ManualSASVerifier = HostSessionArbiter.ManualSASVerifier
    public typealias FrameHandler = @Sendable (UUID, SessionAction, HostQuicServer) async -> Void
    public typealias RejectedInputHandler = HostSessionArbiter.RejectedInputHandler
    public typealias SessionEventHandler = HostSessionArbiter.SessionEventHandler

    public let arbiter: HostSessionArbiter
    public let hostStaticKey: NoisePrivateKey
    public let configuration: HostQuicConfiguration

    let queue: DispatchQueue

    private let ingress: HostQuicIngress

    private let listenerID = UUID()
    private let ownsArbiter: Bool
    var listener: NWListener?
    var releases = ListenerReleases()
    var listeningPort: UInt16?
    var localNetworkHandler: (@Sendable (LocalNetworkNews) -> Void)?
    var isStopped = false
    var serverEpoch: UInt64 = 0
    private var nextServerEpoch: UInt64 = 0
    private var stopCount: UInt64 = 0
    var maxUnauthenticatedConnections: Int
    var unauthenticatedConnectionIDs: Set<UUID> = []
    var rejectedUnauthenticatedConnectionCount = 0
    var startedIncomingConnectionCount = 0
    var excessConnectionRejectedHook: (@Sendable (NWConnection) -> Void)?
    var startingListeners: [UInt64: NWListener] = [:]
    var pendingStartConnections: [UInt64: [PendingStartConnection]] = [:]
    var connectingConnections: [UUID: NWConnection] = [:]

    public init(
        hostStaticKey: NoisePrivateKey,
        peerStore: any PeerStore,
        revokeMarkStore: any RevokeMarkStore = InMemoryRevokeMarkStore(),
        configuration: HostQuicConfiguration = HostQuicConfiguration(),
        pairingRegistry: PairingRegistry = PairingRegistry(),
        clock: @escaping Clock = { Int64(Date().timeIntervalSince1970) },
        manualSASVerifier: @escaping ManualSASVerifier = { _ in false },
        tailnetPeerVerifier: (any TailnetPeerVerifier)? = nil,
        tailscalePeerPolicy: TailscalePeerPolicy? = nil,
        whoisTimeoutSeconds: TimeInterval = 3.0,
        remoteAddressExtractor: @escaping @Sendable (NWConnection)
            -> String? = { TailscaleAddressClassifier.extractRemoteIPAddress(from: $0.endpoint) }
    ) {
        arbiter = HostSessionArbiter(
            hostStaticKey: hostStaticKey,
            peerStore: peerStore,
            revokeMarkStore: revokeMarkStore,
            pairingRegistry: pairingRegistry,
            defaultInputEnabled: configuration.defaultInputEnabled,
            clock: clock,
            manualSASVerifier: manualSASVerifier,
            tailnetPeerVerifier: tailnetPeerVerifier,
            tailscalePeerPolicy: tailscalePeerPolicy,
            whoisTimeoutSeconds: whoisTimeoutSeconds,
            handshakeTimeoutSeconds: configuration.handshakeTimeoutSeconds
        )
        ownsArbiter = true
        self.hostStaticKey = hostStaticKey
        self.configuration = configuration
        maxUnauthenticatedConnections = configuration.maxUnauthenticatedConnections
        ingress = .network(remoteAddress: remoteAddressExtractor)
        queue = DispatchQueue(label: "uk.co.comonad.vetro.host.quic")
    }

    public init(
        arbiter: HostSessionArbiter,
        configuration: HostQuicConfiguration = HostQuicConfiguration(),
        remoteAddressExtractor: @escaping @Sendable (NWConnection)
            -> String? = { TailscaleAddressClassifier.extractRemoteIPAddress(from: $0.endpoint) }
    ) {
        self.init(
            arbiter: arbiter,
            configuration: configuration,
            ingress: .network(remoteAddress: remoteAddressExtractor)
        )
    }

    init(arbiter: HostSessionArbiter, configuration: HostQuicConfiguration, ingress: HostQuicIngress) {
        self.arbiter = arbiter
        ownsArbiter = false
        hostStaticKey = arbiter.hostStaticKey
        self.configuration = configuration
        maxUnauthenticatedConnections = configuration.maxUnauthenticatedConnections
        self.ingress = ingress
        queue = DispatchQueue(label: "uk.co.comonad.vetro.host.quic")
    }

    public var boundPort: UInt16? {
        listeningPort
    }

    public var activePeerPublicKey: NoisePublicKey? {
        get async {
            await arbiter.activePeerPublicKey
        }
    }

    public var activeSessionID: UUID? {
        get async {
            await arbiter.activeSessionID
        }
    }

    public var activeShortAuthenticationString: String? {
        get async {
            await arbiter.activeShortAuthenticationString
        }
    }

    public var currentSessionPhase: SessionPhase? {
        get async {
            await arbiter.currentSessionPhase
        }
    }

    var activeConnection: HostSessionArbiter.ActiveConnection? {
        get async {
            await arbiter.activeConnection
        }
    }

    var acceptedChannels: [UUID: any HostSessionWireChannel] {
        get async {
            await arbiter.acceptedChannels(forListener: listenerID)
        }
    }

    var pendingStartConnectionCount: Int {
        pendingStartConnections.values.reduce(0) { $0 + $1.count }
    }

    public func sessionPhase(for sessionID: UUID) async -> SessionPhase? {
        await arbiter.sessionPhase(for: sessionID)
    }

    public func setFrameHandler(_ handler: FrameHandler?) async {
        guard let handler else {
            await arbiter.setFrameHandler(nil)
            return
        }
        await arbiter.setFrameHandler { [weak self] sessionID, action, _ in
            guard let self else {
                return
            }
            await handler(sessionID, action, self)
        }
    }

    public func setRejectedInputHandler(_ handler: RejectedInputHandler?) async {
        await arbiter.setRejectedInputHandler(handler)
    }

    public func setSessionEventHandler(_ handler: SessionEventHandler?) async {
        await arbiter.setSessionEventHandler(handler)
    }

    public func setManualSASVerifier(_ verifier: @escaping ManualSASVerifier) async {
        await arbiter.setManualSASVerifier(verifier)
    }

    public func setDefaultInputEnabled(_ enabled: Bool) async {
        await arbiter.setDefaultInputEnabled(enabled)
    }

    public func setTailnetPeerVerifier(_ verifier: (any TailnetPeerVerifier)?) async {
        await arbiter.setTailnetPeerVerifier(verifier)
    }

    public func setTailscalePeerPolicy(_ policy: TailscalePeerPolicy?) async {
        await arbiter.setTailscalePeerPolicy(policy)
    }

    public func beginPairing(
        mode: PairingChannelMode,
        ttlSeconds: Int64 = PairingTicket.defaultTTLSeconds,
        preSharedKey: NoisePreSharedKey = .generate()
    ) async -> PairingTicket {
        await arbiter.beginPairing(mode: mode, ttlSeconds: ttlSeconds, preSharedKey: preSharedKey)
    }

    public func endPairing() async {
        await arbiter.endPairing()
    }

    public func setInputEnabled(_ enabled: Bool, forSession sessionID: UUID? = nil) async throws(NetworkAdapterError) {
        try await arbiter.setInputEnabled(enabled, forSession: sessionID)
    }

    public func revokePeer(
        publicKey: NoisePublicKey,
        reason: RevokeSessionReason = .peerRevoked
    ) async throws(NetworkAdapterError) {
        try await arbiter.revokePeer(publicKey: publicKey, reason: reason)
    }

    public func sendFrame(_ frame: WireFrame, forSession sessionID: UUID? = nil) async throws(NetworkAdapterError) {
        try await arbiter.sendFrame(frame, forSession: sessionID)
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
        if !isStopped, let existingListener = listener, case .ready = existingListener.state,
           port != 0, listeningPort == port {
            return port
        }
        let nwListener = try ingress.makeListener(port: port)
        nextServerEpoch &+= 1
        let listenEpoch = nextServerEpoch
        nwListener.newConnectionHandler = { [weak self] incomingConnection in
            Task {
                await self?.acceptIncomingConnection(incomingConnection, acceptedEpoch: listenEpoch)
            }
        }
        startingListeners[listenEpoch] = nwListener
        let readyPort: UInt16
        do throws(NetworkAdapterError) {
            readyPort = try await startListener(nwListener, queue)
        } catch {
            discardStartingListener(for: listenEpoch)
            throw error
        }
        guard stopCount == startStopCount, listenEpoch > serverEpoch else {
            discardStartingListener(for: listenEpoch)
            throw .connectionClosed
        }
        startingListeners.removeValue(forKey: listenEpoch)
        let queuedConnections = pendingStartConnections.removeValue(forKey: listenEpoch) ?? []
        if let listener {
            releases.cancel(listener)
        }
        configureBonjourService(on: nwListener, port: readyPort)
        listener = nwListener
        listeningPort = readyPort
        serverEpoch = listenEpoch
        isStopped = false
        await arbiter.registerListenerEpoch(listenEpoch, for: listenerID)
        guard !isStopped, serverEpoch == listenEpoch else {
            for entry in queuedConnections {
                unauthenticatedConnectionIDs.remove(entry.id)
                abortUnstartedConnection(entry.connection)
            }
            throw .connectionClosed
        }
        for entry in queuedConnections {
            Task {
                await self.handleAdmittedConnection(
                    entry.connection,
                    connectionID: entry.id,
                    acceptedEpoch: listenEpoch
                )
            }
        }
        return readyPort
    }

    public func stop() async {
        stopCount &+= 1
        isStopped = true
        nextServerEpoch &+= 1
        serverEpoch = nextServerEpoch
        unauthenticatedConnectionIDs.removeAll()
        for openListener in [listener].compactMap(\.self) + startingListeners.values {
            releases.cancel(openListener)
        }
        startingListeners.removeAll()
        let queuedStartConnections = Array(pendingStartConnections.values.joined())
        pendingStartConnections.removeAll()
        listener = nil
        listeningPort = nil
        let pendingConnections = Array(connectingConnections.values)
        connectingConnections.removeAll()

        for entry in queuedStartConnections {
            abortUnstartedConnection(entry.connection)
        }
        for pendingConnection in pendingConnections {
            pendingConnection.cancel()
        }
        if ownsArbiter {
            await arbiter.stopAll()
        } else {
            await arbiter.invalidateListener(listenerID)
        }
        await releases.waitUntilPortsAreFree()
    }

    func setReadyDeliverySender(
        _ sender: @escaping @Sendable (QuicStreamChannel, Data) async throws(NetworkAdapterError) -> Void
    ) async {
        await arbiter.setReadyDeliverySender { channel, bytes throws(NetworkAdapterError) in
            if let quicChannel = channel as? QuicStreamChannel {
                try await sender(quicChannel, bytes)
            } else {
                try await channel.sendHandshakeBytes(bytes)
            }
        }
    }
}

extension HostQuicServer {
    func handleAdmittedConnection(
        _ connection: NWConnection,
        connectionID: UUID,
        acceptedEpoch: UInt64
    ) async {
        guard let authenticated = await authenticateAdmittedConnection(
            connection,
            connectionID: connectionID,
            acceptedEpoch: acceptedEpoch
        ) else {
            return
        }
        switch authenticated.peer {
        case let .session(session):
            await arbiter.runActiveSessionLoop(session: session, on: authenticated.channel)
        case let .wordLine(id):
            await arbiter.runWordLine(id)
        case .answered:
            await authenticated.channel.close()
        }
    }

    private func authenticateAdmittedConnection(
        _ connection: NWConnection,
        connectionID: UUID,
        acceptedEpoch: UInt64
    ) async -> (channel: QuicStreamChannel, peer: AuthenticatedPeer)? {
        defer { unauthenticatedConnectionIDs.remove(connectionID) }
        guard let channel = await prepareIncomingChannel(
            connection,
            connectionID: connectionID,
            acceptedEpoch: acceptedEpoch
        ) else {
            return nil
        }
        guard let peer = await authenticateOrRejectIncoming(
            connection,
            on: channel,
            acceptedEpoch: acceptedEpoch
        ) else {
            await channel.close()
            return nil
        }
        return (channel, peer)
    }

    private func authenticateOrRejectIncoming(
        _ connection: NWConnection,
        on channel: QuicStreamChannel,
        acceptedEpoch: UInt64
    ) async -> AuthenticatedPeer? {
        let source = ingress.source(of: connection)
        do throws(IncomingRejection) {
            return try await authenticatePeer(
                on: channel,
                remoteAddress: source.remoteAddress,
                acceptedEpoch: acceptedEpoch
            )
        } catch {
            if !isStopped, acceptedEpoch == serverEpoch {
                await arbiter.sendUnverifiedRejection(of: error.reason, on: channel)
            }
            await ingress.closeRelayFlow(source.relayFlow, after: error)
            return nil
        }
    }

    private func authenticatePeer(
        on channel: QuicStreamChannel,
        remoteAddress: String?,
        acceptedEpoch: UInt64
    ) async throws(IncomingRejection) -> AuthenticatedPeer {
        let channelID = await arbiter.trackAcceptedChannel(channel, listenerID: listenerID)
        do throws(IncomingRejection) {
            let peer = try await admitAndAuthenticatePeer(
                on: channel,
                remoteAddress: remoteAddress,
                acceptedEpoch: acceptedEpoch,
                channelID: channelID
            )
            await arbiter.untrackAcceptedChannel(channelID)
            return peer
        } catch {
            await arbiter.untrackAcceptedChannel(channelID)
            throw error
        }
    }

    private func admitAndAuthenticatePeer(
        on channel: QuicStreamChannel,
        remoteAddress: String?,
        acceptedEpoch: UInt64,
        channelID: UUID
    ) async throws(IncomingRejection) -> AuthenticatedPeer {
        let clientMessage: HandshakeClientMessage
        do throws(NetworkAdapterError) {
            try await arbiter.ensureListenerEpochValid(listenerID: listenerID, epoch: acceptedEpoch)
            let handshakeLifetime = CompositeSocketLifetime()
            handshakeLifetime.register(
                abort: { Task { await channel.close() } },
                waitForClosure: { await channel.close() }
            )
            clientMessage = try await withSocketDeadline(
                deadlineFromNow(seconds: configuration.handshakeTimeoutSeconds),
                lifetime: handshakeLifetime
            ) {
                try await channel.readClientHandshake()
            }
            try await arbiter.ensureListenerEpochValid(listenerID: listenerID, epoch: acceptedEpoch)
        } catch {
            throw .handshakeFailed(error)
        }
        let routeContext = try await arbiter.authorizeTailscalePeer(
            IncomingTailscaleAuthorization(
                ingress: ingress.kind,
                remoteAddress: remoteAddress,
                listenerID: listenerID,
                acceptedEpoch: acceptedEpoch,
                channelID: channelID
            ),
            on: channel
        )
        do throws(NetworkAdapterError) {
            return try await arbiter.authenticateClientMessage(clientMessage, routeContext: routeContext, on: channel)
        } catch {
            throw .handshakeFailed(error)
        }
    }

    func acceptIncomingConnection(_ connection: NWConnection, acceptedEpoch: UInt64) async {
        let isStartingEpoch = startingListeners[acceptedEpoch] != nil
        guard isStartingEpoch || (!isStopped && acceptedEpoch == serverEpoch) else {
            abortUnstartedConnection(connection)
            return
        }
        guard unauthenticatedConnectionIDs.count < maxUnauthenticatedConnections else {
            rejectedUnauthenticatedConnectionCount += 1
            connection.forceCancel()
            excessConnectionRejectedHook?(connection)
            return
        }
        let connectionID = UUID()
        unauthenticatedConnectionIDs.insert(connectionID)
        if isStartingEpoch {
            pendingStartConnections[acceptedEpoch, default: []].append(
                PendingStartConnection(id: connectionID, connection: connection)
            )
            return
        }
        await handleAdmittedConnection(connection, connectionID: connectionID, acceptedEpoch: acceptedEpoch)
    }
}
