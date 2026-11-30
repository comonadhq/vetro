import CoreProtocol
import CryptoNoise
import Foundation
import Network

public struct AuthenticatedPeerSession: Sendable {
    public let peerID: String
    public let peerPublicKey: NoisePublicKey
    public let shortAuthenticationString: String
    public let wasNewlyPaired: Bool
    public let sessionState: SessionStateMachine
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
    public typealias ManualSASVerifier = @Sendable (String) async -> Bool
    public typealias FrameHandler = @Sendable (SessionAction, HostQuicServer) async -> Void
    public typealias RejectedInputHandler = @Sendable (ProtocolError) async -> Void

    private struct ActiveConnection {
        let id: UUID
        let peerPublicKey: NoisePublicKey
        let channel: QuicStreamChannel
        var transport: TransportSession
        var stateMachine: SessionStateMachine
        let shortAuthenticationString: String
    }

    private struct PendingHandshake {
        let peerPublicKey: NoisePublicKey
        let channel: QuicStreamChannel
        var isInvalidated: Bool
    }

    public let hostStaticKey: NoisePrivateKey
    public let configuration: HostQuicConfiguration

    private let peerStore: any PeerStore
    private let pairingRegistry: PairingRegistry
    private let clock: Clock
    private let manualSASVerifier: ManualSASVerifier
    private let queue: DispatchQueue

    private var listener: NWListener?
    private var listeningPort: UInt16?
    private var isStopped = false
    private var activeConnection: ActiveConnection?
    private var pendingHandshakes: [UUID: PendingHandshake] = [:]
    private var frameHandler: FrameHandler?
    private var rejectedInputHandler: RejectedInputHandler?

    public init(
        hostStaticKey: NoisePrivateKey,
        peerStore: any PeerStore,
        configuration: HostQuicConfiguration = HostQuicConfiguration(),
        pairingRegistry: PairingRegistry = PairingRegistry(),
        clock: @escaping Clock = { Int64(Date().timeIntervalSince1970) },
        manualSASVerifier: @escaping ManualSASVerifier = { _ in false }
    ) {
        self.hostStaticKey = hostStaticKey
        self.peerStore = peerStore
        self.configuration = configuration
        self.pairingRegistry = pairingRegistry
        self.clock = clock
        self.manualSASVerifier = manualSASVerifier
        queue = DispatchQueue(label: "com.comonadhq.vetro.host.quic")
    }

    public var boundPort: UInt16? {
        listeningPort
    }

    public var activePeerPublicKey: NoisePublicKey? {
        activeConnection?.peerPublicKey
    }

    public var activeShortAuthenticationString: String? {
        activeConnection?.shortAuthenticationString
    }

    public var currentSessionPhase: SessionPhase? {
        activeConnection?.stateMachine.phase
    }

    public func setFrameHandler(_ handler: FrameHandler?) {
        frameHandler = handler
    }

    public func setRejectedInputHandler(_ handler: RejectedInputHandler?) {
        rejectedInputHandler = handler
    }

    public func beginPairing(
        mode: PairingChannelMode,
        ttlSeconds: Int64 = PairingTicket.defaultTTLSeconds,
        preSharedKey: NoisePreSharedKey = .generate()
    ) async -> PairingTicket {
        await pairingRegistry.issueTicket(
            mode: mode,
            nowUnixSeconds: clock(),
            ttlSeconds: ttlSeconds,
            preSharedKey: preSharedKey
        )
    }

    public func listen(port: UInt16 = 0) async throws(NetworkAdapterError) -> UInt16 {
        let nwListener = try makeHostNWListener(port: port)
        nwListener.newConnectionHandler = { [weak self] incomingConnection in
            Task {
                await self?.handleIncomingConnection(incomingConnection)
            }
        }
        let readyPort = try await startListenerAndAwaitPort(nwListener, queue: queue)
        if configuration.enableBonjour {
            let advertisement = BonjourHostAdvertisement(
                hostName: configuration.hostName,
                hostPublicKey: hostStaticKey.publicKey,
                port: readyPort
            )
            nwListener.service = NWListener.Service(
                name: advertisement.hostName,
                type: BonjourHostAdvertisement.serviceType,
                txtRecord: advertisement.makeTXTRecord()
            )
        }
        listener = nwListener
        listeningPort = readyPort
        isStopped = false
        return readyPort
    }

    public func stop() async {
        isStopped = true
        listener?.cancel()
        listener = nil
        listeningPort = nil
        let pendingChannels = invalidateAllPendingHandshakes()
        for pendingChannel in pendingChannels {
            await pendingChannel.close()
        }
        if let active = activeConnection {
            activeConnection = nil
            await active.channel.close()
        }
    }

    public func setInputEnabled(_ enabled: Bool) throws(NetworkAdapterError) {
        guard var active = activeConnection else {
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
        try await peerStore.revokePeer(publicKey: publicKey)
        let revokedPendingChannels = invalidatePendingHandshakes(for: publicKey)
        for pendingChannel in revokedPendingChannels {
            await pendingChannel.close()
        }
        guard let active = activeConnection, active.peerPublicKey == publicKey else {
            return
        }
        if let payload = try? ControlMessage.revokeSession(reason: reason).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await sendFrame(frame)
        }
        activeConnection = nil
        await active.channel.close()
    }

    public func authenticatePeer(
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let clientMessage = try await channel.readClientHandshake()
        switch clientMessage {
        case let .pairing(ticketID, noiseMessage1):
            return try await authenticatePairingPeer(ticketID: ticketID, noiseMessage1: noiseMessage1, on: channel)
        case let .reconnect(noiseMessage1):
            return try await authenticateReconnectPeer(noiseMessage1: noiseMessage1, on: channel)
        }
    }

    public func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        guard var active = activeConnection else {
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

    public func exchangeFrames(sessionID: UUID) async throws(NetworkAdapterError) {
        while let current = activeConnection, current.id == sessionID {
            let ciphertext = try await current.channel.readLengthPrefixedCiphertext()
            guard var latest = activeConnection, latest.id == sessionID else {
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
                await frameHandler(action, self)
            }
            if case .terminate = action {
                activeConnection = nil
                await latest.channel.close()
                return
            }
        }
    }
}

private extension HostQuicServer {
    func handleIncomingConnection(_ connection: NWConnection) async {
        do {
            try await waitUntilConnectionReady(connection, queue: queue)
        } catch {
            connection.cancel()
            return
        }
        let channel = QuicStreamChannel(connection: connection)
        do {
            _ = try await authenticatePeer(on: channel)
        } catch {
            if let rejectionData = try? HandshakeServerResponse.rejected(error.rejectionCode).encode() {
                try? await channel.sendRaw(rejectionData)
            }
            await channel.close()
            return
        }
        guard let sessionID = activeConnection?.id else {
            return
        }
        do {
            try await exchangeFrames(sessionID: sessionID)
        } catch {
            if activeConnection?.id == sessionID {
                activeConnection = nil
                await channel.close()
            }
        }
    }

    func authenticatePairingPeer(
        ticketID: Data,
        noiseMessage1: Data,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let ticket = try await pairingRegistry.consume(ticketID: ticketID, nowUnixSeconds: clock())
        let responderResult = try runResponderNoiseHandshake(
            hostStaticKey: hostStaticKey,
            pattern: .ikPSK2,
            preSharedKey: ticket.preSharedKey,
            noiseMessage1: noiseMessage1
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        let attemptID = try reserveHandshakeSlot(for: remoteKey, on: channel)
        defer { releaseHandshakeSlot(attemptID) }

        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responderResult.message2).encode()
        try await channel.sendRaw(message2Bytes)

        var transport = responderResult.transport
        try await verifyClientHandshakeConfirmation(on: channel, transport: &transport)
        try ensurePendingAttemptValid(attemptID)

        if ticket.mode.requiresManualSASConfirmation {
            let confirmed = await manualSASVerifier(transport.shortAuthenticationString)
            guard confirmed else {
                throw .manualVerificationDenied
            }
            try ensurePendingAttemptValid(attemptID)
        }
        let wasAlreadyPaired = await (try? peerStore.containsPeer(publicKey: remoteKey)) ?? false
        let peerID = String(remoteKey.hexString.prefix(16))
        let peerName = parseNoiseClientName(from: responderResult.clientPayload) ?? "Paired Client"
        let peer = PairedPeer(id: peerID, name: peerName, publicKey: remoteKey, pairedAtUnixSeconds: clock())
        try await peerStore.savePeer(peer)
        do throws(NetworkAdapterError) {
            try ensurePendingAttemptValid(attemptID)
            try await sendServerHandshakeReady(on: channel, transport: &transport)
            return try await installActiveSession(
                attemptID: attemptID,
                peerID: peerID,
                transport: transport,
                wasNewlyPaired: true,
                on: channel
            )
        } catch {
            if !wasAlreadyPaired {
                try? await peerStore.revokePeer(publicKey: remoteKey)
            }
            throw error
        }
    }

    func authenticateReconnectPeer(
        noiseMessage1: Data,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let responderResult = try runResponderNoiseHandshake(
            hostStaticKey: hostStaticKey,
            pattern: .ik,
            preSharedKey: nil,
            noiseMessage1: noiseMessage1
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        let peers = try await peerStore.loadPeers()
        let allowedKeys = peers.compactMap { try? $0.noisePublicKey() }
        guard responderResult.transport.isRemoteStaticAuthorized(in: allowedKeys) else {
            throw .unauthorizedPeer
        }
        let attemptID = try reserveHandshakeSlot(for: remoteKey, on: channel)
        defer { releaseHandshakeSlot(attemptID) }

        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responderResult.message2).encode()
        try await channel.sendRaw(message2Bytes)

        var transport = responderResult.transport
        try await verifyClientHandshakeConfirmation(on: channel, transport: &transport)
        try ensurePendingAttemptValid(attemptID)
        try await sendServerHandshakeReady(on: channel, transport: &transport)
        let peerID = String(remoteKey.hexString.prefix(16))
        return try await installActiveSession(
            attemptID: attemptID,
            peerID: peerID,
            transport: transport,
            wasNewlyPaired: false,
            on: channel
        )
    }

    func reserveHandshakeSlot(
        for remoteKey: NoisePublicKey,
        on channel: QuicStreamChannel
    ) throws(NetworkAdapterError) -> UUID {
        guard !isStopped else {
            throw .connectionClosed
        }
        for pending in pendingHandshakes.values where !pending.isInvalidated && pending.peerPublicKey != remoteKey {
            throw .hostBusy
        }
        if let existing = activeConnection, existing.peerPublicKey != remoteKey {
            throw .hostBusy
        }
        let attemptID = UUID()
        pendingHandshakes[attemptID] = PendingHandshake(
            peerPublicKey: remoteKey,
            channel: channel,
            isInvalidated: false
        )
        return attemptID
    }

    func ensurePendingAttemptValid(_ attemptID: UUID) throws(NetworkAdapterError) {
        guard !isStopped else {
            throw .connectionClosed
        }
        guard let attempt = pendingHandshakes[attemptID], !attempt.isInvalidated else {
            throw .unauthorizedPeer
        }
    }

    func invalidatePendingHandshakes(for publicKey: NoisePublicKey) -> [QuicStreamChannel] {
        var channels: [QuicStreamChannel] = []
        for (id, var attempt) in pendingHandshakes where attempt.peerPublicKey == publicKey {
            attempt.isInvalidated = true
            pendingHandshakes[id] = attempt
            channels.append(attempt.channel)
        }
        return channels
    }

    func invalidateAllPendingHandshakes() -> [QuicStreamChannel] {
        var channels: [QuicStreamChannel] = []
        for (id, var attempt) in pendingHandshakes {
            attempt.isInvalidated = true
            pendingHandshakes[id] = attempt
            channels.append(attempt.channel)
        }
        return channels
    }

    func releaseHandshakeSlot(_ attemptID: UUID) {
        pendingHandshakes.removeValue(forKey: attemptID)
    }

    func installActiveSession(
        attemptID: UUID,
        peerID: String,
        transport: TransportSession,
        wasNewlyPaired: Bool,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        try ensurePendingAttemptValid(attemptID)
        var machine = SessionStateMachine()
        do {
            try machine.completeHandshake(peerID: peerID, inputEnabled: configuration.defaultInputEnabled)
        } catch {
            throw .protocolViolation(error)
        }
        var staleChannel: QuicStreamChannel?
        if let existing = activeConnection {
            guard existing.peerPublicKey == transport.remoteStaticPublicKey else {
                throw .hostBusy
            }
            staleChannel = existing.channel
        }
        activeConnection = ActiveConnection(
            id: UUID(),
            peerPublicKey: transport.remoteStaticPublicKey,
            channel: channel,
            transport: transport,
            stateMachine: machine,
            shortAuthenticationString: transport.shortAuthenticationString
        )
        await staleChannel?.close()
        return AuthenticatedPeerSession(
            peerID: peerID,
            peerPublicKey: transport.remoteStaticPublicKey,
            shortAuthenticationString: transport.shortAuthenticationString,
            wasNewlyPaired: wasNewlyPaired,
            sessionState: machine
        )
    }
}
