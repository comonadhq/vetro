import CoreProtocol
import CryptoNoise
import Foundation
import Network
import TransportCore

public struct HostQuicConfiguration: Sendable {
    public static let alpn = "vetro-v1"
    public static let protocolPrologue = Data("vetro-quic-v1".utf8)

    public let hostName: String
    public let defaultInputEnabled: Bool
    public let enableBonjour: Bool
    public let handshakeTimeoutSeconds: TimeInterval

    public init(
        hostName: String = "Vetro for Mac",
        defaultInputEnabled: Bool = true,
        enableBonjour: Bool = false,
        handshakeTimeoutSeconds: TimeInterval = 5.0
    ) {
        self.hostName = hostName
        self.defaultInputEnabled = defaultInputEnabled
        self.enableBonjour = enableBonjour
        self.handshakeTimeoutSeconds = max(0.05, handshakeTimeoutSeconds)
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
    private var listener: NWListener?
    private var listeningPort: UInt16?
    private var isStopped = false
    private var serverEpoch: UInt64 = 0
    private var nextServerEpoch: UInt64 = 0
    private var stopCount: UInt64 = 0
    private var startingListeners: [UInt64: NWListener] = [:]
    private var pendingStartConnections: [UInt64: [NWConnection]] = [:]
    private var connectingConnections: [UUID: NWConnection] = [:]

    public init(
        hostStaticKey: NoisePrivateKey,
        peerStore: any PeerStore,
        revokeMarkStore: any RevokeMarkStore = InMemoryRevokeMarkStore(),
        configuration: HostQuicConfiguration = HostQuicConfiguration(),
        pairingRegistry: PairingRegistry = PairingRegistry(),
        clock: @escaping Clock = { Int64(Date().timeIntervalSince1970) },
        manualSASVerifier: @escaping ManualSASVerifier = { _ in false },
        tailnetPeerVerifier: (any TailnetPeerVerifier)? = nil,
        tailscalePeerPolicy: TailscalePeerPolicy = .anyOnlineTailnetPeer,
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
        startListener: @Sendable (NWListener, DispatchQueue) async throws(NetworkAdapterError) -> UInt16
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
            discardStartingListener(for: listenEpoch, listener: nwListener)
            throw error
        }
        guard stopCount == startStopCount, listenEpoch > serverEpoch else {
            discardStartingListener(for: listenEpoch, listener: nwListener)
            throw .connectionClosed
        }
        startingListeners.removeValue(forKey: listenEpoch)
        let queuedConnections = pendingStartConnections.removeValue(forKey: listenEpoch) ?? []
        listener?.cancel()
        configureBonjourService(on: nwListener, port: readyPort)
        listener = nwListener
        listeningPort = readyPort
        serverEpoch = listenEpoch
        isStopped = false
        await arbiter.registerListenerEpoch(listenEpoch, for: listenerID)
        for queuedConnection in queuedConnections {
            Task {
                await self.handleIncomingConnection(queuedConnection, acceptedEpoch: listenEpoch)
            }
        }
        return readyPort
    }

    public func stop() async {
        stopCount &+= 1
        isStopped = true
        nextServerEpoch &+= 1
        serverEpoch = nextServerEpoch
        let pendingListeners = Array(startingListeners.values)
        startingListeners.removeAll()
        let queuedStartConnections = Array(pendingStartConnections.values.joined())
        pendingStartConnections.removeAll()
        listener?.cancel()
        listener = nil
        listeningPort = nil
        let pendingConnections = Array(connectingConnections.values)
        connectingConnections.removeAll()

        for pendingListener in pendingListeners {
            pendingListener.cancel()
        }
        for queuedConnection in queuedStartConnections {
            abortUnstartedConnection(queuedConnection)
        }
        for pendingConnection in pendingConnections {
            pendingConnection.cancel()
        }
        if ownsArbiter {
            await arbiter.stopAll()
        } else {
            await arbiter.invalidateListener(listenerID)
        }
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

private extension HostQuicServer {
    func handleIncomingConnection(_ connection: NWConnection, acceptedEpoch: UInt64) async {
        guard let channel = await prepareIncomingChannel(connection, acceptedEpoch: acceptedEpoch) else {
            return
        }
        guard let session = await authenticateOrRejectIncoming(
            connection,
            on: channel,
            acceptedEpoch: acceptedEpoch
        ) else {
            await channel.close()
            return
        }
        await arbiter.runActiveSessionLoop(session: session, on: channel)
    }

    func prepareIncomingChannel(
        _ connection: NWConnection,
        acceptedEpoch: UInt64
    ) async -> QuicStreamChannel? {
        guard !isStopped, acceptedEpoch == serverEpoch else {
            abortUnstartedConnection(connection)
            return nil
        }
        let connectionID = UUID()
        connectingConnections[connectionID] = connection
        let targetQueue = queue
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { connection.cancel() })
        do {
            try await withSocketDeadline(
                deadlineFromNow(seconds: configuration.handshakeTimeoutSeconds),
                lifetime: lifetime
            ) {
                try await waitUntilConnectionReady(connection, queue: targetQueue)
            }
        } catch {
            connectingConnections.removeValue(forKey: connectionID)
            connection.cancel()
            return nil
        }
        connectingConnections.removeValue(forKey: connectionID)
        guard !isStopped, acceptedEpoch == serverEpoch else {
            connection.cancel()
            return nil
        }
        return QuicStreamChannel(connection: connection)
    }

    func authenticateOrRejectIncoming(
        _ connection: NWConnection,
        on channel: QuicStreamChannel,
        acceptedEpoch: UInt64
    ) async -> AuthenticatedPeerSession? {
        let source = ingress.source(of: connection)
        do throws(IncomingRejection) {
            return try await authenticatePeer(
                on: channel,
                remoteAddress: source.remoteAddress,
                acceptedEpoch: acceptedEpoch
            )
        } catch {
            if !isStopped, acceptedEpoch == serverEpoch,
               let rejectionData = try? HandshakeServerResponse.rejected(error.reason.rejectionCode).encode() {
                try? await channel.sendRaw(rejectionData)
            }
            await ingress.closeRelayFlow(source.relayFlow, after: error)
            return nil
        }
    }

    func authenticatePeer(
        on channel: QuicStreamChannel,
        remoteAddress: String?,
        acceptedEpoch: UInt64
    ) async throws(IncomingRejection) -> AuthenticatedPeerSession? {
        let channelID = await arbiter.trackAcceptedChannel(channel, listenerID: listenerID)
        do throws(IncomingRejection) {
            let session = try await admitAndAuthenticatePeer(
                on: channel,
                remoteAddress: remoteAddress,
                acceptedEpoch: acceptedEpoch,
                channelID: channelID
            )
            await arbiter.untrackAcceptedChannel(channelID)
            return session
        } catch {
            await arbiter.untrackAcceptedChannel(channelID)
            throw error
        }
    }

    func admitAndAuthenticatePeer(
        on channel: QuicStreamChannel,
        remoteAddress: String?,
        acceptedEpoch: UInt64,
        channelID: UUID
    ) async throws(IncomingRejection) -> AuthenticatedPeerSession? {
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
        if case .tailnetRelay = ingress, remoteAddress == nil {
            throw .peerRejected(.tailscalePeerDenied("the relay flow has no tailnet peer"))
        }
        let routeContext = try await arbiter.authorizeTailscalePeer(
            remoteAddress: remoteAddress,
            listenerID: listenerID,
            acceptedEpoch: acceptedEpoch,
            channelID: channelID,
            on: channel
        )
        do throws(NetworkAdapterError) {
            return try await arbiter.authenticateClientMessage(clientMessage, routeContext: routeContext, on: channel)
        } catch {
            throw .handshakeFailed(error)
        }
    }

    func acceptIncomingConnection(_ connection: NWConnection, acceptedEpoch: UInt64) async {
        if startingListeners[acceptedEpoch] != nil {
            pendingStartConnections[acceptedEpoch, default: []].append(connection)
            return
        }
        await handleIncomingConnection(connection, acceptedEpoch: acceptedEpoch)
    }

    func discardStartingListener(for listenEpoch: UInt64, listener nwListener: NWListener) {
        startingListeners.removeValue(forKey: listenEpoch)
        let queuedConnections = pendingStartConnections.removeValue(forKey: listenEpoch) ?? []
        for queuedConnection in queuedConnections {
            abortUnstartedConnection(queuedConnection)
        }
        nwListener.cancel()
    }

    func abortUnstartedConnection(_ connection: NWConnection) {
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.stateUpdateHandler = nil
                connection.forceCancel()
            case .failed, .cancelled:
                connection.stateUpdateHandler = nil
            case .setup, .waiting, .preparing:
                break
            @unknown default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func configureBonjourService(on nwListener: NWListener, port: UInt16) {
        guard configuration.enableBonjour else {
            return
        }
        let advertisement = BonjourHostAdvertisement(
            hostName: configuration.hostName,
            hostPublicKey: hostStaticKey.publicKey,
            port: port
        )
        nwListener.service = NWListener.Service(
            name: advertisement.hostName,
            type: BonjourHostAdvertisement.serviceType,
            txtRecord: advertisement.makeTXTRecord()
        )
    }
}
