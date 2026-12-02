import CoreProtocol
import CryptoNoise
import Foundation
import Network
import TransportCore

public struct ManualSASRequest: Equatable, Sendable {
    public let ticketID: Data
    public let attemptID: UUID
    public let shortAuthenticationString: String
}

public enum HostSessionEvent: Sendable {
    case connected(AuthenticatedPeerSession)
    case disconnected(sessionID: UUID, peerPublicKey: NoisePublicKey, wasPreempted: Bool)
}

public struct HostQuicConfiguration: Sendable {
    public static let alpn = "vetro-v1"
    public static let protocolPrologue = Data("vetro-quic-v1".utf8)

    public let hostName: String
    public let defaultInputEnabled: Bool
    public let enableBonjour: Bool

    public init(
        hostName: String = "Vetro Host",
        defaultInputEnabled: Bool = true,
        enableBonjour: Bool = false
    ) {
        self.hostName = hostName
        self.defaultInputEnabled = defaultInputEnabled
        self.enableBonjour = enableBonjour
    }
}

public actor HostQuicServer {
    public typealias Clock = @Sendable () -> Int64
    public typealias ManualSASVerifier = @Sendable (ManualSASRequest) async -> Bool
    public typealias FrameHandler = @Sendable (UUID, SessionAction, HostQuicServer) async -> Void
    public typealias RejectedInputHandler = @Sendable (ProtocolError) async -> Void
    public typealias SessionEventHandler = @Sendable (HostSessionEvent) async -> Void

    struct ActiveConnection {
        let id: UUID
        let peerPublicKey: NoisePublicKey
        let revocationGeneration: UInt64
        let channel: QuicStreamChannel
        var transport: TransportSession
        var stateMachine: SessionStateMachine
        let shortAuthenticationString: String
        let transportKind: PeerTransportKind
        let remoteAddress: String?
        var tailscalePeerIdentity: TailscalePeerIdentity?
        var tailscalePolicyGeneration: UInt64
        var tailscaleLocalAPIGeneration: UInt64?
    }

    struct PendingHandshake {
        let peerPublicKey: NoisePublicKey
        let channel: QuicStreamChannel
        let serverEpoch: UInt64
        let revocationGeneration: UInt64
        var isPersistingPeer: Bool
        var isInvalidated: Bool
    }

    public let hostStaticKey: NoisePrivateKey
    public let configuration: HostQuicConfiguration

    let peerStore: any PeerStore
    let pairingRegistry: PairingRegistry
    let clock: Clock
    var manualSASVerifier: ManualSASVerifier
    var defaultInputEnabled: Bool
    var tailscaleLocalAPIClient: (any TailscaleLocalAPIClient)?
    var tailscaleLocalAPIGeneration: UInt64 = 0
    var tailscalePeerPolicy: TailscalePeerPolicy
    var tailscalePolicyGeneration: UInt64 = 0
    let whoisTimeoutSeconds: TimeInterval
    let remoteAddressExtractor: @Sendable (NWConnection) -> String?
    let queue: DispatchQueue

    private var listener: NWListener?
    private var listeningPort: UInt16?
    var isStopped = false
    var serverEpoch: UInt64 = 0
    private var nextServerEpoch: UInt64 = 0
    private var stopCount: UInt64 = 0
    private var startingListeners: [UInt64: NWListener] = [:]
    private var pendingStartConnections: [UInt64: [NWConnection]] = [:]
    var activeConnection: ActiveConnection?
    var displacedConnections: [UUID: ActiveConnection] = [:]
    var liveSessionIDs: Set<UUID> = []
    var connectingConnections: [UUID: NWConnection] = [:]
    var acceptedChannels: [UUID: QuicStreamChannel] = [:]
    var activeWhoisTasks: [UUID: Task<TailscalePeerIdentity, any Error>] = [:]
    var pendingHandshakes: [UUID: PendingHandshake] = [:]
    var activeManualSASTasks: [UUID: Task<Bool, Never>] = [:]
    var pairingOfferGeneration: UInt64 = 0
    var activeManualOfferID: UUID?
    var revocationGenerations: [NoisePublicKey: UInt64] = [:]
    var activeRevocations: [NoisePublicKey: Int] = [:]
    var committedPairingRevocationGenerations: [NoisePublicKey: UInt64] = [:]
    var activeSavedPairingAttempts: [NoisePublicKey: [UUID: UInt64]] = [:]
    var readyDeliverySender: @Sendable (QuicStreamChannel, Data) async throws(NetworkAdapterError) -> Void = {
        try await $0.sendRaw($1)
    }

    private var frameHandler: FrameHandler?
    private var rejectedInputHandler: RejectedInputHandler?
    var sessionEventHandler: SessionEventHandler?

    public init(
        hostStaticKey: NoisePrivateKey,
        peerStore: any PeerStore,
        configuration: HostQuicConfiguration = HostQuicConfiguration(),
        pairingRegistry: PairingRegistry = PairingRegistry(),
        clock: @escaping Clock = { Int64(Date().timeIntervalSince1970) },
        manualSASVerifier: @escaping ManualSASVerifier = { _ in false },
        tailscaleLocalAPIClient: (any TailscaleLocalAPIClient)? = nil,
        tailscalePeerPolicy: TailscalePeerPolicy = .anyOnlineTailnetPeer,
        whoisTimeoutSeconds: TimeInterval = 3.0,
        remoteAddressExtractor: @escaping @Sendable (NWConnection)
            -> String? = { TailscaleAddressClassifier.extractRemoteIPAddress(from: $0.endpoint) }
    ) {
        self.hostStaticKey = hostStaticKey
        self.peerStore = peerStore
        self.configuration = configuration
        self.pairingRegistry = pairingRegistry
        self.clock = clock
        self.manualSASVerifier = manualSASVerifier
        self.tailscaleLocalAPIClient = tailscaleLocalAPIClient
        self.tailscalePeerPolicy = tailscalePeerPolicy
        self.whoisTimeoutSeconds = max(0.1, whoisTimeoutSeconds)
        self.remoteAddressExtractor = remoteAddressExtractor
        defaultInputEnabled = configuration.defaultInputEnabled
        queue = DispatchQueue(label: "uk.co.comonad.vetro.host.quic")
    }

    public var boundPort: UInt16? {
        listeningPort
    }

    public var activePeerPublicKey: NoisePublicKey? {
        activeConnection?.peerPublicKey
    }

    public var activeSessionID: UUID? {
        activeConnection?.id
    }

    public var activeShortAuthenticationString: String? {
        activeConnection?.shortAuthenticationString
    }

    public var currentSessionPhase: SessionPhase? {
        activeConnection?.stateMachine.phase
    }

    public func sessionPhase(for sessionID: UUID) -> SessionPhase? {
        guard let active = activeConnection, active.id == sessionID else {
            return nil
        }
        return active.stateMachine.phase
    }

    public func setFrameHandler(_ handler: FrameHandler?) {
        frameHandler = handler
    }

    public func setRejectedInputHandler(_ handler: RejectedInputHandler?) {
        rejectedInputHandler = handler
    }

    public func setSessionEventHandler(_ handler: SessionEventHandler?) {
        sessionEventHandler = handler
    }

    public func setManualSASVerifier(_ verifier: @escaping ManualSASVerifier) {
        manualSASVerifier = verifier
    }

    public func setDefaultInputEnabled(_ enabled: Bool) {
        defaultInputEnabled = enabled
    }

    public func beginPairing(
        mode: PairingChannelMode,
        ttlSeconds: Int64 = PairingTicket.defaultTTLSeconds,
        preSharedKey: NoisePreSharedKey = .generate()
    ) async -> PairingTicket {
        pairingOfferGeneration &+= 1
        let offerGeneration = pairingOfferGeneration
        activeManualOfferID = nil
        cancelAllManualSASTasks()
        let ticket = await pairingRegistry.issueTicket(
            mode: mode,
            nowUnixSeconds: clock(),
            ttlSeconds: ttlSeconds,
            preSharedKey: preSharedKey
        )
        if pairingOfferGeneration == offerGeneration, mode.requiresManualSASConfirmation {
            activeManualOfferID = ticket.offerID
        }
        return ticket
    }

    public func listen(port: UInt16 = 0) async throws(NetworkAdapterError) -> UInt16 {
        try await listen(port: port, startListener: startListenerAndAwaitPort)
    }

    func listen(
        port: UInt16,
        startListener: @Sendable (NWListener, DispatchQueue) async throws(NetworkAdapterError) -> UInt16
    ) async throws(NetworkAdapterError) -> UInt16 {
        if !isStopped,
           let existingListener = listener,
           case .ready = existingListener.state,
           port != 0,
           listeningPort == port {
            return port
        }
        let startStopCount = stopCount
        let nwListener = try makeHostNWListener(port: port)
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
        let previousListener = listener
        previousListener?.cancel()
        configureBonjourService(on: nwListener, port: readyPort)
        listener = nwListener
        listeningPort = readyPort
        serverEpoch = listenEpoch
        isStopped = false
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
        let unauthenticatedChannels = Array(acceptedChannels.values)
        acceptedChannels.removeAll()
        let inFlightWhoisTasks = Array(activeWhoisTasks.values)
        activeWhoisTasks.removeAll()
        let pendingChannels = invalidateAllPendingHandshakes()
        pairingOfferGeneration &+= 1
        activeManualOfferID = nil
        cancelAllManualSASTasks()
        let activeChannel = activeConnection?.channel
        activeConnection = nil
        let displacedChannels = displacedConnections.values.map(\.channel)
        displacedConnections.removeAll()
        liveSessionIDs.removeAll()

        for whoisTask in inFlightWhoisTasks {
            whoisTask.cancel()
        }

        for pendingListener in pendingListeners {
            pendingListener.cancel()
        }
        for queuedConnection in queuedStartConnections {
            abortUnstartedConnection(queuedConnection)
        }
        for pendingConnection in pendingConnections {
            pendingConnection.cancel()
        }
        for channel in unauthenticatedChannels {
            await channel.close()
        }
        for pendingChannel in pendingChannels {
            await pendingChannel.close()
        }
        for displacedChannel in displacedChannels {
            await displacedChannel.close()
        }
        await activeChannel?.close()
    }

    public func setInputEnabled(_ enabled: Bool, forSession sessionID: UUID? = nil) throws(NetworkAdapterError) {
        guard var active = activeConnection, sessionID == nil || active.id == sessionID else {
            throw .connectionClosed
        }
        do {
            try active.stateMachine.setInputEnabled(enabled)
        } catch {
            throw .protocolViolation(error)
        }
        activeConnection = active
    }

    public func revokePeer(
        publicKey: NoisePublicKey,
        reason: String = "peer revoked"
    ) async throws(NetworkAdapterError) {
        activeRevocations[publicKey, default: 0] += 1
        defer { decrementActiveRevocation(for: publicKey) }
        committedPairingRevocationGenerations.removeValue(forKey: publicKey)
        activeSavedPairingAttempts.removeValue(forKey: publicKey)
        revocationGenerations[publicKey, default: 0] &+= 1
        for pendingChannel in invalidatePendingHandshakes(for: publicKey) {
            await pendingChannel.close()
        }
        try await peerStore.revokePeer(publicKey: publicKey)
        committedPairingRevocationGenerations.removeValue(forKey: publicKey)
        activeSavedPairingAttempts.removeValue(forKey: publicKey)
        revocationGenerations[publicKey, default: 0] &+= 1
        for pendingChannel in invalidatePendingHandshakes(for: publicKey) {
            await pendingChannel.close()
        }
        await disconnectDisplacedSessions(for: publicKey)
        guard let active = activeConnection, active.peerPublicKey == publicKey else {
            return
        }
        if let payload = try? ControlMessage.revokeSession(reason: reason).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await sendFrame(frame, forSession: active.id)
        }
        if activeConnection?.id == active.id {
            activeConnection = nil
        }
        await active.channel.close()
    }
}

public extension HostQuicServer {
    func authenticatePeer(
        on channel: QuicStreamChannel,
        remoteAddress: String? = nil
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        guard let session = try await authenticatePeer(
            on: channel,
            remoteAddress: remoteAddress,
            acceptedEpoch: serverEpoch
        ) else {
            throw .connectionClosed
        }
        return session
    }

    func sendFrame(_ frame: WireFrame, forSession sessionID: UUID? = nil) async throws(NetworkAdapterError) {
        guard var active = activeConnection,
              sessionID == nil || active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else {
            throw .connectionClosed
        }
        let ciphertext: Data
        do {
            ciphertext = try active.transport.encrypt(frame.encode())
        } catch {
            throw .noise(error)
        }
        activeConnection = active
        try await active.channel.sendLengthPrefixedCiphertext(ciphertext)
    }

    func exchangeFrames(sessionID: UUID) async throws(NetworkAdapterError) {
        while let current = activeConnection,
              current.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(current) {
            let ciphertext = try await current.channel.readLengthPrefixedCiphertext()
            guard var latest = activeConnection,
                  latest.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(latest)
            else {
                return
            }
            let plaintext: Data
            do {
                plaintext = try latest.transport.decrypt(ciphertext)
            } catch {
                activeConnection = latest
                throw .noise(error)
            }
            let action: SessionAction
            do throws(ProtocolError) {
                let frame = try WireFrame.decode(plaintext)
                if frame.channel == .control,
                   case .setInputEnabled = try ControlMessage.decode(frame.payload) {
                    throw ProtocolError.inputDisabledByHost
                }
                action = try latest.stateMachine.handleIncomingFrame(frame)
            } catch ProtocolError.inputDisabledByHost {
                activeConnection = latest
                if let rejectedInputHandler {
                    await rejectedInputHandler(.inputDisabledByHost)
                }
                continue
            } catch {
                activeConnection = latest
                throw .protocolViolation(error)
            }
            activeConnection = latest
            if let frameHandler {
                await frameHandler(sessionID, action, self)
            }
            if case .terminate = action {
                if activeConnection?.id == sessionID {
                    activeConnection = nil
                }
                await latest.channel.close()
                return
            }
        }
    }
}

extension HostQuicServer {
    var pendingStartConnectionCount: Int {
        pendingStartConnections.values.reduce(0) { $0 + $1.count }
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
}

private extension HostQuicServer {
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
