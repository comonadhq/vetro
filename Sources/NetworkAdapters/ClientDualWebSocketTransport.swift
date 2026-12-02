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
        case .localNetwork, .tailscaleDirect:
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

    func url(forPath path: String) throws(NetworkAdapterError) -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw .connectionFailed("malformed Dual-WSS base URL")
        }
        let scheme = components.scheme?.lowercased() ?? ""
        let host = components.host?.lowercased() ?? ""
        let isLoopback = host == "127.0.0.1" || host == "::1" || host == "localhost"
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

    public let clientStaticKey: NoisePrivateKey
    private let maxPendingMediaFrames: Int

    private var urlSession: URLSession?
    private var delegate: DualWebSocketSessionDelegate?
    private var controlTask: URLSessionWebSocketTask?
    private var mediaTask: URLSessionWebSocketTask?
    private var controlTransport: TransportSession?
    private var mediaSendTransport: TransportSession?
    private var mediaReceiveTransport: TransportSession?
    private var controlQueue: [WireFrame] = []
    private var mediaQueue: [WireFrame] = []
    private var inboundWaiters: [CheckedContinuation<Result<WireFrame, NetworkAdapterError>, Never>] = []
    private var inboundTerminalError: NetworkAdapterError?
    private var controlReaderTask: Task<Void, Never>?
    private var mediaReaderTask: Task<Void, Never>?
    private var isClosing = false
    public private(set) var droppedInboundMediaFrameCount: UInt64 = 0

    public init(
        clientStaticKey: NoisePrivateKey,
        maxPendingMediaFrames: Int = defaultMaxPendingMediaFrames
    ) {
        self.clientStaticKey = clientStaticKey
        self.maxPendingMediaFrames = max(1, maxPendingMediaFrames)
    }

    public func pair(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        ticketID: Data,
        preSharedKey: NoisePreSharedKey,
        clientName: String = "Vetro Client",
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

    public func probe(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
    ) async throws(NetworkAdapterError) -> DualWebSocketProbeResult {
        let clampedTimeout = max(0.05, timeoutSeconds)
        let startedAt = ContinuousClock.now
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let session = makeURLSession(delegate: sessionDelegate, timeoutSeconds: clampedTimeout)
        defer { session.invalidateAndCancel() }

        let controlWS = try openWebSocketTask(
            session: session,
            endpoint: endpoint,
            path: HostDualWebSocketServer.controlPath,
            timeoutSeconds: clampedTimeout
        )
        defer { controlWS.cancel(with: .normalClosure, reason: nil) }

        var handshake = try makeClientHandshakeState(
            pattern: .ik,
            hostPublicKey: hostPublicKey,
            preSharedKey: nil
        )
        let message1: Data
        do {
            message1 = try handshake.writeMessage(payload: Data())
        } catch {
            throw .noise(error)
        }
        let clientWire = try HandshakeClientMessage.probe(noiseMessage1: message1).encode()
        try await sendBinary(clientWire, on: controlWS, delegate: sessionDelegate, timeoutSeconds: clampedTimeout)
        let serverRespBytes = try await receiveBinary(
            on: controlWS,
            delegate: sessionDelegate,
            timeoutSeconds: clampedTimeout
        )
        let serverResponse = try HandshakeServerResponse.decode(serverRespBytes)
        let message2 = try extractAcceptedMessage2(serverResponse)
        var finalized = try completeInitiatorHandshake(handshake: &handshake, message2: message2)
        try await completeControlConfirmation(
            on: controlWS,
            transport: &finalized.controlSession,
            delegate: sessionDelegate,
            timeoutSeconds: clampedTimeout
        )

        let mediaWS = try openWebSocketTask(
            session: session,
            endpoint: endpoint,
            path: HostDualWebSocketServer.mediaPath,
            timeoutSeconds: clampedTimeout
        )
        defer { mediaWS.cancel(with: .normalClosure, reason: nil) }
        _ = try await bindMediaLane(
            subsession: finalized.mediaSubsession,
            mode: .probe,
            on: mediaWS,
            delegate: sessionDelegate,
            timeoutSeconds: clampedTimeout
        )
        let elapsed = startedAt.duration(to: .now)
        let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        return DualWebSocketProbeResult(
            shortAuthenticationString: finalized.controlSession.shortAuthenticationString,
            latencyMs: max(1, ms)
        )
    }

    public func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        if frame.channel.webSocketLane == .media {
            guard let mediaTask, var mediaSend = mediaSendTransport, let delegate else {
                throw .connectionClosed
            }
            let ciphertext: Data
            do {
                ciphertext = try mediaSend.encrypt(frame.encode())
            } catch {
                throw .noise(error)
            }
            mediaSendTransport = mediaSend
            try await sendBinary(ciphertext, on: mediaTask, delegate: delegate, timeoutSeconds: 15.0)
            return
        }
        guard let controlTask, var control = controlTransport, let delegate else {
            throw .connectionClosed
        }
        let ciphertext: Data
        do {
            ciphertext = try control.encrypt(frame.encode())
        } catch {
            throw .noise(error)
        }
        controlTransport = control
        try await sendBinary(ciphertext, on: controlTask, delegate: delegate, timeoutSeconds: 15.0)
    }

    public func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if let next = dequeueNextInboundFrame() {
            return next
        }
        if let terminalError = inboundTerminalError {
            throw terminalError
        }
        guard controlTask != nil else {
            throw .connectionClosed
        }
        let result: Result<WireFrame, NetworkAdapterError> = await withCheckedContinuation { continuation in
            if let next = dequeueNextInboundFrame() {
                continuation.resume(returning: .success(next))
            } else if let terminalError = inboundTerminalError {
                continuation.resume(returning: .failure(terminalError))
            } else {
                inboundWaiters.append(continuation)
            }
        }
        return try result.get()
    }

    public func close() async {
        isClosing = true
        controlReaderTask?.cancel()
        mediaReaderTask?.cancel()
        controlReaderTask = nil
        mediaReaderTask = nil
        finishInboundQueue(with: .connectionClosed)
        controlQueue.removeAll()
        mediaQueue.removeAll()
        controlTask?.cancel(with: .normalClosure, reason: nil)
        mediaTask?.cancel(with: .normalClosure, reason: nil)
        controlTask = nil
        mediaTask = nil
        controlTransport = nil
        mediaSendTransport = nil
        mediaReceiveTransport = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        delegate = nil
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

    func establishSession(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        mode: ConnectMode,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> DualWebSocketHandshakeResult {
        await close()
        isClosing = false
        let clampedTimeout = max(0.5, timeoutSeconds)
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: endpoint.isQuickTunnel)
        let session = makeURLSession(delegate: sessionDelegate, timeoutSeconds: clampedTimeout)

        let controlWS: URLSessionWebSocketTask
        do throws(NetworkAdapterError) {
            controlWS = try openWebSocketTask(
                session: session,
                endpoint: endpoint,
                path: HostDualWebSocketServer.controlPath,
                timeoutSeconds: clampedTimeout
            )
        } catch {
            session.invalidateAndCancel()
            throw error
        }

        do throws(NetworkAdapterError) {
            let finalized = try await runControlHandshake(
                on: controlWS,
                hostPublicKey: hostPublicKey,
                mode: mode,
                delegate: sessionDelegate,
                timeoutSeconds: clampedTimeout
            )
            let mediaWS = try openWebSocketTask(
                session: session,
                endpoint: endpoint,
                path: HostDualWebSocketServer.mediaPath,
                timeoutSeconds: clampedTimeout
            )
            let boundMedia: TransportSession
            do throws(NetworkAdapterError) {
                boundMedia = try await bindMediaLane(
                    subsession: finalized.mediaSubsession,
                    mode: .session,
                    on: mediaWS,
                    delegate: sessionDelegate,
                    timeoutSeconds: clampedTimeout
                )
            } catch {
                mediaWS.cancel(with: .normalClosure, reason: nil)
                throw error
            }
            installActiveLanes(
                session: session,
                delegate: sessionDelegate,
                control: (controlWS, finalized.controlSession),
                media: (mediaWS, boundMedia)
            )
            _ = finalized.controlSession.handshakeHash
            return DualWebSocketHandshakeResult(
                shortAuthenticationString: finalized.controlSession.shortAuthenticationString,
                hostPublicKey: finalized.controlSession.remoteStaticPublicKey
            )
        } catch {
            controlWS.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
            throw error
        }
    }

    func installActiveLanes(
        session: URLSession,
        delegate sessionDelegate: DualWebSocketSessionDelegate,
        control: (task: URLSessionWebSocketTask, transport: TransportSession),
        media: (task: URLSessionWebSocketTask, transport: TransportSession)
    ) {
        urlSession = session
        delegate = sessionDelegate
        controlTask = control.task
        mediaTask = media.task
        controlTransport = control.transport
        mediaSendTransport = media.transport
        mediaReceiveTransport = media.transport
        controlQueue.removeAll()
        mediaQueue.removeAll()
        droppedInboundMediaFrameCount = 0
        inboundTerminalError = nil

        let controlWS = control.task
        let mediaWS = media.task
        controlReaderTask = Task {
            await self.runInboundReader(isMedia: false, task: controlWS, delegate: sessionDelegate)
        }
        mediaReaderTask = Task {
            await self.runInboundReader(isMedia: true, task: mediaWS, delegate: sessionDelegate)
        }
    }

    func dequeueNextInboundFrame() -> WireFrame? {
        if !controlQueue.isEmpty {
            return controlQueue.removeFirst()
        }
        if !mediaQueue.isEmpty {
            return mediaQueue.removeFirst()
        }
        return nil
    }

    func enqueueInboundFrame(_ frame: WireFrame, isMedia: Bool) {
        if !inboundWaiters.isEmpty {
            let waiter = inboundWaiters.removeFirst()
            waiter.resume(returning: .success(frame))
            return
        }
        if isMedia {
            while mediaQueue.count >= maxPendingMediaFrames {
                mediaQueue.removeFirst()
                droppedInboundMediaFrameCount &+= 1
            }
            mediaQueue.append(frame)
        } else {
            controlQueue.append(frame)
        }
    }

    func finishInboundQueue(with error: NetworkAdapterError) {
        if inboundTerminalError == nil {
            inboundTerminalError = error
        }
        let waiters = inboundWaiters
        inboundWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(returning: .failure(error))
        }
    }

    func runInboundReader(
        isMedia: Bool,
        task: URLSessionWebSocketTask,
        delegate sessionDelegate: DualWebSocketSessionDelegate
    ) async {
        while !isClosing, !Task.isCancelled {
            let ciphertext: Data
            do throws(NetworkAdapterError) {
                ciphertext = try await receiveBinaryUnbounded(on: task, delegate: sessionDelegate)
            } catch {
                if !isMedia, !isClosing {
                    finishInboundQueue(with: error)
                }
                return
            }
            let frame: WireFrame
            do throws(NetworkAdapterError) {
                frame = try decryptInboundFrame(ciphertext, isMedia: isMedia)
            } catch {
                if !isClosing {
                    finishInboundQueue(with: error)
                }
                return
            }
            enqueueInboundFrame(frame, isMedia: isMedia)
        }
    }

    func decryptInboundFrame(_ ciphertext: Data, isMedia: Bool) throws(NetworkAdapterError) -> WireFrame {
        let plaintext: Data
        if isMedia {
            guard var media = mediaReceiveTransport else {
                throw .connectionClosed
            }
            do {
                plaintext = try media.decrypt(ciphertext)
            } catch {
                mediaReceiveTransport = media
                throw .noise(error)
            }
            mediaReceiveTransport = media
        } else {
            guard var control = controlTransport else {
                throw .connectionClosed
            }
            do {
                plaintext = try control.decrypt(ciphertext)
            } catch {
                controlTransport = control
                throw .noise(error)
            }
            controlTransport = control
        }
        do throws(ProtocolError) {
            return try WireFrame.decode(plaintext)
        } catch {
            throw .protocolViolation(error)
        }
    }
}
