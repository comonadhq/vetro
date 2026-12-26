import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

public enum PeerTransportKind: Equatable, Sendable {
    case localNetwork
    case tailscaleDirect
    case cloudflareNamedTunnel
    case cloudflareQuickTunnel

    public var isCloudflareTunnel: Bool {
        switch self {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            true
        case .localNetwork, .tailscaleDirect:
            false
        }
    }
}

public struct ManualSASRequest: Equatable, Sendable {
    public let ticketID: Data
    public let attemptID: UUID
    public let shortAuthenticationString: String
}

public struct QuickTunnelApprovalRequest: Equatable, Sendable {
    public let ticketID: Data
    public let attemptID: UUID
    public let peerName: String
    public let shortAuthenticationString: String
}

public struct AuthenticatedPeerSession: Sendable {
    public let sessionID: UUID
    public let peerID: String
    public let peerPublicKey: NoisePublicKey
    public let shortAuthenticationString: String
    public let wasNewlyPaired: Bool
    public let sessionState: SessionStateMachine
    public let transportKind: PeerTransportKind

    public init(
        sessionID: UUID,
        peerID: String,
        peerPublicKey: NoisePublicKey,
        shortAuthenticationString: String,
        wasNewlyPaired: Bool,
        sessionState: SessionStateMachine,
        transportKind: PeerTransportKind = .localNetwork
    ) {
        self.sessionID = sessionID
        self.peerID = peerID
        self.peerPublicKey = peerPublicKey
        self.shortAuthenticationString = shortAuthenticationString
        self.wasNewlyPaired = wasNewlyPaired
        self.sessionState = sessionState
        self.transportKind = transportKind
    }
}

public enum HostSessionEvent: Sendable {
    case connected(AuthenticatedPeerSession)
    case pairingStarted(offerID: UUID)
    case pairingFailed(offerID: UUID)
    case phoneWentSilent(sessionID: UUID)
    case disconnected(sessionID: UUID, peerPublicKey: NoisePublicKey, wasPreempted: Bool)
}

protocol HostSessionMediaSender: AnyObject, Sendable {
    func enqueueMediaFrame(_ frame: WireFrame) async
    func endSurface(_ revision: UInt64) async
    func flushAudio() async
    func closeMedia() async
    func congestionSample() async -> TunnelCongestionSample
}

extension HostSessionMediaSender {
    func flushAudio() async {}

    func congestionSample() async -> TunnelCongestionSample {
        TunnelCongestionSample(
            controlRTT: nil,
            pendingMediaFrames: 0,
            oldestUnwrittenMediaAge: nil,
            droppedMediaFrames: 0,
            sentMediaFrames: 0,
            videoRecovery: .streaming
        )
    }
}

protocol HostSessionWireChannel: AnyObject, Sendable {
    func sendHandshakeBytes(_ data: Data) async throws(NetworkAdapterError)
    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data
    func sendEncryptedFrame(
        _ ciphertext: Data,
        performAuthorizedSubmit: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool
    func sendSelectedEncryptedFrame(
        _ performSelectionAndSubmit: @escaping SelectedCiphertextSubmit
    ) async throws(NetworkAdapterError)
    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data
    func readEncryptedFrame(maxCiphertextBytes: Int) async throws(NetworkAdapterError) -> Data
    func setDisconnectHandler(_ handler: (@Sendable () -> Void)?) async
    func close() async
    func closeWithFinalFrame(_ ciphertext: Data) async
    func closeGracefully() async
}

extension HostSessionWireChannel {
    func closeWithFinalFrame(_: Data) async {
        await close()
    }

    func closeGracefully() async {
        await close()
    }
}

struct PeerRouteContext: Sendable {
    let listenerID: UUID
    let acceptedEpoch: UInt64
    let transportKind: PeerTransportKind
    let remoteAddress: String?
    let tailscalePeerIdentity: TailscalePeerIdentity?
    let tailscaleLocalAPIGeneration: UInt64?
    let requiresQuickTunnelApproval: Bool
}

struct PendingMedia: Sendable {
    let transport: TransportSession
    let rollback: @Sendable () async -> Void
}

struct MediaSubsessionRegistration: Sendable {
    let mediaSender: any HostSessionMediaSender
    let awaitBind: (@Sendable () async throws(NetworkAdapterError) -> Void)?
    let finishAttach: (@Sendable () async throws(NetworkAdapterError) -> Void)?
    let activateMedia: (@Sendable () async -> Void)?
    let rejectBoundMedia: (@Sendable (HandshakeRejectionCode) async -> Void)?
    let rollback: @Sendable () async -> Void

    init(
        mediaSender: any HostSessionMediaSender,
        awaitBind: (@Sendable () async throws(NetworkAdapterError) -> Void)?,
        finishAttach: (@Sendable () async throws(NetworkAdapterError) -> Void)?,
        activateMedia: (@Sendable () async -> Void)?,
        rejectBoundMedia: (@Sendable (HandshakeRejectionCode) async -> Void)? = nil,
        rollback: @escaping @Sendable () async -> Void
    ) {
        self.mediaSender = mediaSender
        self.awaitBind = awaitBind
        self.finishAttach = finishAttach
        self.activateMedia = activateMedia
        self.rejectBoundMedia = rejectBoundMedia
        self.rollback = rollback
    }
}

public actor HostSessionArbiter {
    public typealias Clock = @Sendable () -> Int64
    public typealias ManualSASVerifier = @Sendable (ManualSASRequest) async -> Bool
    public typealias QuickTunnelApprovalVerifier = @Sendable (QuickTunnelApprovalRequest) async -> Bool
    public typealias FrameHandler = @Sendable (UUID, SessionAction, HostSessionArbiter) async -> Void
    public typealias RejectedInputHandler = @Sendable (ProtocolError) async -> Void
    public typealias SessionEventHandler = @Sendable (HostSessionEvent) async -> Void
    public typealias PowerActionHandler = @Sendable (ShortPowerActionRequest) async -> PowerActionResult

    typealias MediaSubsessionRegistrar = @Sendable (
        UUID,
        DualWebSocketSubsession
    ) async throws(NetworkAdapterError) -> MediaSubsessionRegistration
    typealias MediaProbeRegistrar = @Sendable (DualWebSocketSubsession) async throws(NetworkAdapterError) -> Void

    struct ActiveConnection {
        let id: UUID
        let listenerID: UUID
        let listenerEpoch: UInt64
        let peerPublicKey: NoisePublicKey
        let revocationGeneration: UInt64
        let channel: any HostSessionWireChannel
        let mediaSender: (any HostSessionMediaSender)?
        var transport: TransportSession
        var stateMachine: SessionStateMachine
        let shortAuthenticationString: String
        let transportKind: PeerTransportKind
        let remoteAddress: String?
        var tailscalePeerIdentity: TailscalePeerIdentity?
        var tailscalePolicyGeneration: UInt64
        var tailscaleLocalAPIGeneration: UInt64?
        var unprovenTailnetChecksInARow = 0
    }

    struct PendingHandshake {
        let peerPublicKey: NoisePublicKey
        let channel: any HostSessionWireChannel
        let listenerID: UUID
        let serverEpoch: UInt64
        let revocationGeneration: UInt64
        var isPersistingPeer: Bool
        var isInvalidated: Bool
        var pendingMedia: PendingMedia?
    }

    public let hostStaticKey: NoisePrivateKey

    let peerStore: any PeerStore
    let revokeMarkStore: any RevokeMarkStore
    let pairingRegistry: PairingRegistry
    let clock: Clock
    var manualSASVerifier: ManualSASVerifier
    var quickTunnelApprovalVerifier: QuickTunnelApprovalVerifier
    var defaultInputEnabled: Bool
    var tailnetPeerVerifier: (any TailnetPeerVerifier)?
    var tailscaleLocalAPIGeneration: UInt64 = 0
    var tailnetSignerLoginName: String?
    var tailscalePeerPolicy: TailscalePeerPolicy?
    var tailscalePolicyGeneration: UInt64 = 0
    let whoisTimeoutSeconds: TimeInterval
    let handshakeTimeoutSeconds: TimeInterval
    let writeTimeoutSeconds: TimeInterval
    let controlHeartbeatPolicy: ControlHeartbeatPolicy
    let firstSessionMessageLimit: FirstSessionMessageLimit
    let localProtocolFeatures: ProtocolFeatureSet

    var listenerEpochs: [UUID: ListenerEpochState] = [:]
    var isRejectingNewSessionsForUpdate = false
    var activeConnection: ActiveConnection?
    var displacedConnections: [UUID: ActiveConnection] = [:]
    var displacementWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    var inFlightControlSends: Set<UUID> = []
    var inFlightControlSendWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    var liveSessionIDs: Set<UUID> = []
    var sessionHeartbeats: [UUID: ControlHeartbeat] = [:]
    var heartbeatTasks: [UUID: Task<Void, Never>] = [:]
    var holdWatches: [UUID: HoldWatch] = [:]
    var silenceLimit = Duration.seconds(2)
    var controlSendQueues: [UUID: [QueuedHostControlSend]] = [:]
    var quicMediaQueues: [UUID: MediaLaneQueues] = [:]
    var quicSpaceWaiters: [QuicLane: [CheckedContinuation<Result<Void, NetworkAdapterError>, Never>]] = [:]
    var controlSendWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    var controlWriterTasks: [UUID: (id: UUID, task: Task<Void, Never>)] = [:]
    static let defaultMaxPendingFrameActions = 256

    var maxPendingFrameActions = defaultMaxPendingFrameActions
    var maxConcurrentPowerActions = defaultMaxConcurrentPowerActions
    var openShortRequests: [ShortRequestMode: Int] = [:]
    private(set) var noiseHandshakeAttemptCount = 0
    var frameDispatchContinuations: [UUID: AsyncStream<SessionAction>.Continuation] = [:]
    var frameDispatchTasks: [UUID: Task<Void, Never>] = [:]
    var acceptedChannels: [UUID: TrackedAcceptedChannel] = [:]
    var activeWhoisTasks: [UUID: Task<TailscalePeerIdentity, any Error>] = [:]
    var tailnetNodeIDWriteWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    var pendingHandshakes: [UUID: PendingHandshake] = [:]
    var activeApprovalTasks: [UUID: Task<Bool, Never>] = [:]
    let arbiterID = UUID()
    var pairingOfferGeneration: UInt64 = 0
    var activePairingOfferID: UUID?
    var revocationGenerations: [NoisePublicKey: UInt64] = [:]
    var activeRevocations: [NoisePublicKey: Int] = [:]
    var activePeerRevokeCalls: [NoisePublicKey: Int] = [:]
    var unsavedRevokeMarks: Set<NoisePublicKey> = []
    var inFlightPairingSaves: [NoisePublicKey: Int] = [:]
    var inFlightPairingSaveWaiters: [NoisePublicKey: [UUID: CheckedContinuation<Void, Never>]] = [:]
    var clearingRevokeMarks: Set<NoisePublicKey> = []
    var revokeMarkClearWaiters: [NoisePublicKey: [UUID: CheckedContinuation<Void, Never>]] = [:]
    var committedPairingRevocationGenerations: [NoisePublicKey: UInt64] = [:]
    var activeSavedPairingAttempts: [NoisePublicKey: [UUID: UInt64]] = [:]
    var readyDeliverySender: @Sendable (any HostSessionWireChannel, Data) async throws(NetworkAdapterError) -> Void = {
        try await $0.sendHandshakeBytes($1)
    }

    var controlWriteInterceptor: (
        @Sendable (
            Data,
            @escaping @Sendable () async throws(NetworkAdapterError) -> Void
        ) async throws(NetworkAdapterError) -> Void
    )?

    var frameHandler: FrameHandler?
    var rejectedInputHandler: RejectedInputHandler?
    var rejectedPreNegotiationCareHandler: (@Sendable (PreNegotiationCareRejection) async -> Void)?
    var sessionEventHandler: SessionEventHandler?
    var powerActionHandler: PowerActionHandler?
    var statusHandler: StatusHandler?
    var pairingRollbackObserver: (@Sendable (NoisePublicKey) async -> Void)?
    var revokeWaitObserver: (@Sendable (NoisePublicKey) async -> Void)?

    public init(
        hostStaticKey: NoisePrivateKey,
        peerStore: any PeerStore,
        revokeMarkStore: any RevokeMarkStore = InMemoryRevokeMarkStore(),
        pairingRegistry: PairingRegistry = PairingRegistry(),
        defaultInputEnabled: Bool = true,
        clock: @escaping Clock = { Int64(Date().timeIntervalSince1970) },
        manualSASVerifier: @escaping ManualSASVerifier = { _ in false },
        quickTunnelApprovalVerifier: @escaping QuickTunnelApprovalVerifier = { _ in false },
        tailnetPeerVerifier: (any TailnetPeerVerifier)? = nil,
        tailscalePeerPolicy: TailscalePeerPolicy? = nil,
        whoisTimeoutSeconds: TimeInterval = 3.0,
        handshakeTimeoutSeconds: TimeInterval = 5.0,
        writeTimeoutSeconds: TimeInterval = 15.0,
        controlHeartbeatPolicy: ControlHeartbeatPolicy = .default,
        firstSessionMessageLimit: FirstSessionMessageLimit = FirstSessionMessageLimit(),
        localProtocolFeatures: ProtocolFeatureSet = .v1Baseline
    ) {
        self.hostStaticKey = hostStaticKey
        self.peerStore = peerStore
        self.revokeMarkStore = revokeMarkStore
        self.pairingRegistry = pairingRegistry
        self.defaultInputEnabled = defaultInputEnabled
        self.clock = clock
        self.manualSASVerifier = manualSASVerifier
        self.quickTunnelApprovalVerifier = quickTunnelApprovalVerifier
        self.tailnetPeerVerifier = tailnetPeerVerifier
        self.tailscalePeerPolicy = tailscalePeerPolicy
        self.whoisTimeoutSeconds = max(0.1, whoisTimeoutSeconds)
        self.handshakeTimeoutSeconds = max(0.05, handshakeTimeoutSeconds)
        self.writeTimeoutSeconds = max(0.05, writeTimeoutSeconds)
        self.controlHeartbeatPolicy = controlHeartbeatPolicy
        self.firstSessionMessageLimit = firstSessionMessageLimit
        self.localProtocolFeatures = localProtocolFeatures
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

    public var activeTransportKind: PeerTransportKind? {
        activeConnection?.transportKind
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

    public func setRejectedPreNegotiationCareHandler(
        _ handler: (@Sendable (PreNegotiationCareRejection) async -> Void)?
    ) {
        rejectedPreNegotiationCareHandler = handler
    }

    public func setSessionEventHandler(_ handler: SessionEventHandler?) {
        sessionEventHandler = handler
    }

    func recordNoiseHandshakeAttempt() {
        noiseHandshakeAttemptCount += 1
    }

    func setReadyDeliverySender(
        _ sender: @escaping @Sendable (any HostSessionWireChannel, Data) async throws(NetworkAdapterError) -> Void
    ) {
        readyDeliverySender = sender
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

    func isListenerEpochValid(listenerID: UUID, epoch: UInt64) -> Bool {
        listenerEpochs[listenerID]?.current == epoch
    }

    func ensureListenerEpochValid(listenerID: UUID, epoch: UInt64) throws(NetworkAdapterError) {
        guard isListenerEpochValid(listenerID: listenerID, epoch: epoch) else {
            throw .connectionClosed
        }
    }

    public func setManualSASVerifier(_ verifier: @escaping ManualSASVerifier) {
        manualSASVerifier = verifier
    }

    public func setQuickTunnelApprovalVerifier(_ verifier: @escaping QuickTunnelApprovalVerifier) {
        quickTunnelApprovalVerifier = verifier
    }

    public func setDefaultInputEnabled(_ enabled: Bool) {
        defaultInputEnabled = enabled
    }

    public func beginPairing(
        mode: PairingChannelMode,
        ttlSeconds: Int64 = PairingTicket.defaultTTLSeconds,
        preSharedKey: NoisePreSharedKey = .generate()
    ) async -> PairingTicket {
        await issuePairingOffer(mode: mode, ttlSeconds: ttlSeconds, preSharedKey: preSharedKey)
    }

    public func setInputEnabled(_ enabled: Bool, forSession sessionID: UUID? = nil) throws(NetworkAdapterError) {
        if var active = activeConnection, sessionID == nil || active.id == sessionID {
            do {
                try active.stateMachine.setInputEnabled(enabled)
            } catch {
                throw .protocolViolation(error)
            }
            activeConnection = active
            return
        }
        if let sessionID, var displaced = displacedConnections[sessionID] {
            do {
                try displaced.stateMachine.setInputEnabled(enabled)
            } catch {
                throw .protocolViolation(error)
            }
            displacedConnections[sessionID] = displaced
            return
        }
        throw .connectionClosed
    }

    public func revokePeer(
        publicKey: NoisePublicKey,
        reason: RevokeSessionReason = .peerRevoked
    ) async throws(NetworkAdapterError) {
        try await revokePeers([publicKey], reason: reason, persistMarkFirst: true)
    }

    public func endActiveSession(sessionID: UUID, reason: RevokeSessionReason) async {
        await disconnectSession(sessionID: sessionID, reason: reason)
    }

    public func sendFrame(_ frame: WireFrame, forSession sessionID: UUID? = nil) async throws(NetworkAdapterError) {
        _ = try await sendFrameIfAuthorized(frame, forSession: sessionID, authorization: nil)
    }

    public func sendFrameIfAuthorized(
        _ frame: WireFrame,
        forSession sessionID: UUID? = nil,
        authorization: ControlSendAuthorization?
    ) async throws(NetworkAdapterError) -> Bool {
        if let authorization, !authorization.isAuthorized() {
            return false
        }
        guard let active = activeConnection,
              sessionID == nil || active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else { throw .connectionClosed }
        if frame.channel.webSocketLane == .media {
            if let mediaSender = active.mediaSender {
                await mediaSender.enqueueMediaFrame(frame)
            } else {
                try await enqueueQuicMediaFrame(frame, forSession: active.id)
            }
            return true
        }
        return try await enqueueHostControlFrame(frame, forSession: active.id, authorization: authorization)
    }

    public func stopAll() async {
        await endPairing()
        for listenerID in Array(listenerEpochs.keys) {
            await invalidateListener(listenerID)
        }
        await endPairing()
    }
}

public extension HostSessionArbiter {
    func negotiatedFeatures(for sessionID: UUID) -> ProtocolFeatureSet? {
        guard let active = activeConnection, active.id == sessionID else {
            return nil
        }
        return active.stateMachine.negotiatedFeatures
    }
}
