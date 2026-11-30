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

    struct ActiveConnection {
        let id: UUID
        let peerPublicKey: NoisePublicKey
        let channel: QuicStreamChannel
        var transport: TransportSession
        var stateMachine: SessionStateMachine
        let shortAuthenticationString: String
    }

    struct PendingHandshake {
        let peerPublicKey: NoisePublicKey
        let channel: QuicStreamChannel
        let revocationGeneration: UInt64
        var isInvalidated: Bool
    }

    public let hostStaticKey: NoisePrivateKey
    public let configuration: HostQuicConfiguration

    let peerStore: any PeerStore
    let pairingRegistry: PairingRegistry
    let clock: Clock
    let manualSASVerifier: ManualSASVerifier
    let queue: DispatchQueue

    private var listener: NWListener?
    private var listeningPort: UInt16?
    var isStopped = false
    var activeConnection: ActiveConnection?
    var pendingHandshakes: [UUID: PendingHandshake] = [:]
    var revocationGenerations: [NoisePublicKey: UInt64] = [:]
    var activeRevocations: [NoisePublicKey: Int] = [:]
    var pairingSaveGenerations: [NoisePublicKey: UInt64] = [:]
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
        activeRevocations[publicKey, default: 0] += 1
        defer {
            let remaining = (activeRevocations[publicKey] ?? 1) - 1
            if remaining <= 0 {
                activeRevocations.removeValue(forKey: publicKey)
            } else {
                activeRevocations[publicKey] = remaining
            }
        }
        revocationGenerations[publicKey, default: 0] &+= 1
        for pendingChannel in invalidatePendingHandshakes(for: publicKey) {
            await pendingChannel.close()
        }
        try await peerStore.revokePeer(publicKey: publicKey)
        revocationGenerations[publicKey, default: 0] &+= 1
        for pendingChannel in invalidatePendingHandshakes(for: publicKey) {
            await pendingChannel.close()
        }
        guard let active = activeConnection, active.peerPublicKey == publicKey else {
            return
        }
        if let payload = try? ControlMessage.revokeSession(reason: reason).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await sendFrame(frame)
        }
        if activeConnection?.id == active.id {
            activeConnection = nil
        }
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
