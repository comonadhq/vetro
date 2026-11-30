import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Observation
import RateControl
import TransportCore

struct ActivePairingOffer: Equatable, Sendable {
    let ticket: PairingTicket
    let mode: PairingChannelMode
    let qrURI: String
    let manualHostAddress: String
    let manualPort: UInt16
    let manualPublicKeyFingerprint: String
    let manualPreSharedKeyBase64: String
    var pendingManualSAS: String?
}

@MainActor
@Observable
final class HostSessionController {
    let server: HostQuicServer
    let captureCoordinator: CaptureSessionCoordinator
    let inputEngine: InputEngine
    let hostPublicKey: NoisePublicKey

    private struct PendingManualSASWaiter {
        let ticketID: Data
        let attemptID: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let peerStore: any PeerStore
    private let accessibilityChecker: any AccessibilityPermissionChecking
    private let screenRecordingChecker: any ScreenRecordingPermissionChecking
    private let displayBoundsResolver: @Sendable (UInt32) -> DisplayBounds
    private let hostDisplayName: String
    private var manualSASWaiter: PendingManualSASWaiter?
    private var cancelledManualSASAttempts: Set<UUID> = []
    private var onSharingBadgeChange: ((Bool, Bool) -> Void)?

    private(set) var isHosting = false
    private(set) var listeningPort: UInt16?
    private(set) var isSharingBadgeVisible = false
    private(set) var isCaptureActive = false
    private(set) var isViewOnly = false
    private(set) var isForcedViewOnly = false
    private(set) var accessibilityBannerMessage: String?
    private(set) var screenRecordingBannerMessage: String?
    private(set) var activeSessionID: UUID?
    private(set) var activePeerPublicKey: NoisePublicKey?
    private(set) var activePeerName: String?
    private(set) var activeShortAuthenticationString: String?
    private(set) var pairedPeers: [PairedPeer] = []
    private(set) var activePairingOffer: ActivePairingOffer?
    private(set) var lastErrorMessage: String?

    init(
        hostStaticKey: NoisePrivateKey = NoisePrivateKey(),
        hostName: String = Host.current().localizedName ?? "Vetro Host",
        enableBonjour: Bool = true,
        peerStore: any PeerStore = KeychainPeerStore(),
        captureSource: any DisplayCaptureSource = ScreenCaptureKitSource(),
        encoderFactory: @escaping CaptureSessionCoordinator.EncoderFactory = { config throws(CaptureError) in
            try VideoToolboxEncoder(configuration: config)
        },
        inputInjector: any HIDEventInjector = CGEventInjector(),
        accessibilityChecker: any AccessibilityPermissionChecking = SystemAccessibilityPermissionChecker(),
        screenRecordingChecker: any ScreenRecordingPermissionChecking = SystemScreenRecordingPermissionChecker(),
        displayBoundsResolver: @escaping @Sendable (UInt32) -> DisplayBounds = { DisplayBounds.forDisplay($0) },
        clock: @escaping HostQuicServer.Clock = { Int64(Date().timeIntervalSince1970) }
    ) {
        self.peerStore = peerStore
        self.accessibilityChecker = accessibilityChecker
        self.screenRecordingChecker = screenRecordingChecker
        self.displayBoundsResolver = displayBoundsResolver
        hostDisplayName = hostName
        hostPublicKey = hostStaticKey.publicKey
        server = HostQuicServer(
            hostStaticKey: hostStaticKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(
                hostName: hostName,
                defaultInputEnabled: true,
                enableBonjour: enableBonjour
            ),
            clock: clock
        )
        captureCoordinator = CaptureSessionCoordinator(captureSource: captureSource, encoderFactory: encoderFactory)
        inputEngine = InputEngine(injector: inputInjector, permissionChecker: accessibilityChecker)
    }

    func setSharingBadgeObserver(_ observer: ((Bool, Bool) -> Void)?) {
        onSharingBadgeChange = observer
        observer?(isSharingBadgeVisible, isViewOnly)
    }

    func startHosting(port: UInt16 = 0) async throws {
        lastErrorMessage = nil
        await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: false)
        await installServerCallbacks()
        let boundPort = try await server.listen(port: port)
        listeningPort = boundPort
        isHosting = true
        pairedPeers = await (try? peerStore.loadPeers()) ?? []
    }

    func stopHosting() async {
        resolvePendingManualSAS(false)
        await inputEngine.endSession(nil, reason: .stopHosting)
        await captureCoordinator.stop()
        await server.stop()
        isHosting = false
        listeningPort = nil
        activePairingOffer = nil
        clearActiveSessionState()
    }

    @discardableResult
    func beginPairing(
        mode: PairingChannelMode,
        advertisedHost: String = "127.0.0.1"
    ) async throws -> ActivePairingOffer {
        guard isHosting, let port = listeningPort else {
            throw NetworkAdapterError.connectionClosed
        }
        resolvePendingManualSAS(false)
        let ticket = await server.beginPairing(mode: mode)
        let endpoint = try TransportRoute.parse("lan://\(advertisedHost):\(port)")
        let payload = try PairingPayload(
            hostPublicKey: hostPublicKey,
            preSharedKey: ticket.preSharedKey,
            expiresAtUnixSeconds: ticket.expiresAtUnixSeconds,
            endpoints: [endpoint.canonicalString],
            hostName: hostDisplayName
        )
        let offer = ActivePairingOffer(
            ticket: ticket,
            mode: mode,
            qrURI: payload.encodeURI(),
            manualHostAddress: advertisedHost,
            manualPort: port,
            manualPublicKeyFingerprint: Self.formattedFingerprint(hostPublicKey),
            manualPreSharedKeyBase64: ticket.preSharedKey.rawBytes.base64EncodedString(),
            pendingManualSAS: nil
        )
        activePairingOffer = offer
        return offer
    }

    func approveManualSAS() {
        guard let waiter = manualSASWaiter,
              waiter.ticketID == activePairingOffer?.ticket.ticketID
        else {
            resolvePendingManualSAS(false)
            return
        }
        resolvePendingManualSAS(true)
    }

    func denyManualSAS() {
        resolvePendingManualSAS(false)
    }

    func setViewOnly(_ enabled: Bool) async {
        if !enabled, isForcedViewOnly {
            isViewOnly = true
            notifyBadgeObserver()
            return
        }
        isViewOnly = enabled
        let targetSessionID = activeSessionID
        await server.setDefaultInputEnabled(!enabled)
        try? await server.setInputEnabled(!enabled, forSession: targetSessionID)
        await inputEngine.setInputEnabled(
            !enabled,
            forSession: targetSessionID,
            releaseReason: .viewOnlyEnabled
        )
        if let targetSessionID,
           let payload = try? ControlMessage.setInputEnabled(!enabled).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await server.sendFrame(frame, forSession: targetSessionID)
        }
        notifyBadgeObserver()
    }

    func recheckPermissions() async {
        await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: true)
    }

    func revokePeer(_ peer: PairedPeer) async throws {
        let publicKey: NoisePublicKey
        do {
            publicKey = try peer.noisePublicKey()
        } catch {
            throw NetworkAdapterError.noise(error)
        }
        if activePeerPublicKey == publicKey {
            await inputEngine.endSession(activeSessionID, reason: .revocation)
            await captureCoordinator.stop()
            clearActiveSessionState()
        }
        try await server.revokePeer(publicKey: publicKey)
        pairedPeers = await (try? peerStore.loadPeers()) ?? []
    }

    func refreshPairedPeers() async {
        pairedPeers = await (try? peerStore.loadPeers()) ?? []
    }
}

private extension HostSessionController {
    func installServerCallbacks() async {
        await server.setManualSASVerifier { [weak self] request in
            guard let self else {
                return false
            }
            return await self.awaitManualSASConfirmation(request)
        }
        await server.setSessionEventHandler { [weak self] event in
            await self?.handleSessionEvent(event)
        }
        await server.setFrameHandler { [weak self] sessionID, action, host in
            await self?.handleSessionAction(sessionID: sessionID, action: action, on: host)
        }
    }

    func awaitManualSASConfirmation(_ request: ManualSASRequest) async -> Bool {
        defer {
            cancelledManualSASAttempts.remove(request.attemptID)
        }
        guard activePairingOffer?.ticket.ticketID == request.ticketID, !Task.isCancelled else {
            return false
        }
        resolvePendingManualSAS(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if cancelledManualSASAttempts.remove(request.attemptID) != nil
                    || Task.isCancelled
                    || activePairingOffer?.ticket.ticketID != request.ticketID {
                    continuation.resume(returning: false)
                    return
                }
                if var offer = activePairingOffer {
                    offer.pendingManualSAS = request.shortAuthenticationString
                    activePairingOffer = offer
                }
                manualSASWaiter = PendingManualSASWaiter(
                    ticketID: request.ticketID,
                    attemptID: request.attemptID,
                    continuation: continuation
                )
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelManualSAS(attemptID: request.attemptID)
            }
        }
    }

    func cancelManualSAS(attemptID: UUID) {
        if let waiter = manualSASWaiter, waiter.attemptID == attemptID {
            resolvePendingManualSAS(false)
        } else {
            cancelledManualSASAttempts.insert(attemptID)
        }
    }

    func resolvePendingManualSAS(_ approved: Bool) {
        if let waiter = manualSASWaiter {
            manualSASWaiter = nil
            if var offer = activePairingOffer, offer.ticket.ticketID == waiter.ticketID {
                offer.pendingManualSAS = nil
                activePairingOffer = offer
            }
            waiter.continuation.resume(returning: approved)
        } else if var offer = activePairingOffer {
            offer.pendingManualSAS = nil
            activePairingOffer = offer
        }
    }

    func applyExplicitPermissionCheck(releaseHeldInputsOnLoss: Bool) async {
        let accessibilityTrusted = accessibilityChecker.isAccessibilityTrusted()
        if accessibilityTrusted {
            let wasForced = isForcedViewOnly
            isForcedViewOnly = false
            accessibilityBannerMessage = nil
            await inputEngine.flushPendingReleasesIfTrusted()
            if wasForced {
                await server.setDefaultInputEnabled(!isViewOnly)
                if let sessionID = activeSessionID {
                    try? await server.setInputEnabled(!isViewOnly, forSession: sessionID)
                    await inputEngine.setInputEnabled(!isViewOnly, forSession: sessionID)
                }
            }
        } else {
            isForcedViewOnly = true
            isViewOnly = true
            accessibilityBannerMessage =
                "Accessibility permission is missing. Vetro Host is in forced view-only mode."
            await server.setDefaultInputEnabled(false)
            try? await server.setInputEnabled(false, forSession: activeSessionID)
            if releaseHeldInputsOnLoss {
                await inputEngine.setInputEnabled(
                    false,
                    forSession: activeSessionID,
                    releaseReason: .permissionRevoked
                )
            }
        }

        let screenGranted = screenRecordingChecker.isScreenRecordingGranted()
        screenRecordingBannerMessage = screenGranted
            ? nil
            : "Screen Recording permission is required to stream macOS displays."
        notifyBadgeObserver()
    }

    func handleSessionEvent(_ event: HostSessionEvent) async {
        switch event {
        case let .connected(session):
            if activeSessionID != nil, activeSessionID != session.sessionID {
                await captureCoordinator.stop()
            }
            await inputEngine.activateSession(session.sessionID, inputEnabled: !isViewOnly)
            activeSessionID = session.sessionID
            activePeerPublicKey = session.peerPublicKey
            activeShortAuthenticationString = session.shortAuthenticationString
            activePairingOffer = nil
            let latestPeers = await (try? peerStore.loadPeers()) ?? []
            guard activeSessionID == session.sessionID else {
                return
            }
            pairedPeers = latestPeers
            activePeerName = latestPeers.first { $0.publicKeyHex == session.peerPublicKey.hexString }?.name ?? session
                .peerID
            isSharingBadgeVisible = true
            notifyBadgeObserver()
        case let .disconnected(sessionID, _, _):
            await inputEngine.endSession(sessionID, reason: .disconnect)
            guard activeSessionID == sessionID else {
                return
            }
            await captureCoordinator.stop()
            clearActiveSessionState()
        }
    }

    func handleSessionAction(sessionID: UUID, action: SessionAction, on host: HostQuicServer) async {
        guard activeSessionID == sessionID else {
            return
        }
        switch action {
        case let .acceptInput(event):
            guard let phase = await host.sessionPhase(for: sessionID) else {
                return
            }
            do {
                try await inputEngine.handleInput(event, sessionID: sessionID, sessionPhase: phase)
            } catch InputEngineError.accessibilityPermissionMissing {
                await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: true)
            } catch InputEngineError.protocolViolation(.inputDisabledByHost), InputEngineError.sessionInactive {
                return
            } catch {
                lastErrorMessage = "\(error)"
            }
        case let .acceptControl(message):
            await handleControlMessage(message, sessionID: sessionID, on: host)
        case .acceptMediaFrame:
            break
        case .terminate:
            guard activeSessionID == sessionID else {
                return
            }
            await inputEngine.endSession(sessionID, reason: .disconnect)
            await captureCoordinator.stop()
            clearActiveSessionState()
        }
    }

    func handleControlMessage(_ message: ControlMessage, sessionID: UUID, on host: HostQuicServer) async {
        guard activeSessionID == sessionID else {
            return
        }
        switch message {
        case let .hello(_, deviceName, supportsHEVC):
            activePeerName = deviceName
            let displays = await (try? captureCoordinator.listDisplays()) ?? []
            guard activeSessionID == sessionID else {
                return
            }
            if let payload = try? ControlMessage.welcome(
                   protocolVersion: ControlMessage.currentProtocolVersion,
                   hostName: hostDisplayName,
                   displays: displays,
                   inputEnabled: !isViewOnly
               ).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
            await startCaptureForActiveSession(for: sessionID, codec: supportsHEVC ? .hevc : .h264)
        case let .selectDisplay(displayID):
            if let switched = try? await captureCoordinator.selectDisplay(displayID),
               activeSessionID == sessionID {
                await inputEngine.updateDisplayBounds(displayBoundsResolver(switched.id))
            }
        case .requestKeyframe:
            await captureCoordinator.requestKeyframe()
        case let .ping(timestampMs):
            if let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        case .welcome, .focusWindow, .setInputEnabled, .pong, .clipboardText, .revokeSession:
            break
        }
    }

    func startCaptureForActiveSession(for sessionID: UUID, codec: VideoCodec) async {
        guard activeSessionID == sessionID else {
            return
        }
        let hostServer = server
        do {
            let display = try await captureCoordinator.start(
                displayID: nil,
                codec: codec,
                profile: .localNetwork,
                onEncodedPacket: { packet in
                    guard let encoded = try? packet.encode(),
                          let frame = try? WireFrame(channel: .video, payload: encoded)
                    else {
                        return
                    }
                    try? await hostServer.sendFrame(frame, forSession: sessionID)
                }
            )
            guard activeSessionID == sessionID, isSharingBadgeVisible else {
                await captureCoordinator.stop()
                isCaptureActive = false
                return
            }
            isCaptureActive = true
            await inputEngine.updateDisplayBounds(displayBoundsResolver(display.id))
        } catch CaptureError.encoderInvalidated {
            isCaptureActive = false
        } catch CaptureError.screenRecordingPermissionDenied {
            isCaptureActive = false
            screenRecordingBannerMessage = "Screen Recording permission is required to stream macOS displays."
        } catch {
            if codec == .hevc, activeSessionID == sessionID, isSharingBadgeVisible {
                await startCaptureForActiveSession(for: sessionID, codec: .h264)
                return
            }
            isCaptureActive = false
            lastErrorMessage = "\(error)"
        }
    }

    func clearActiveSessionState() {
        isSharingBadgeVisible = false
        isCaptureActive = false
        activeSessionID = nil
        activePeerPublicKey = nil
        activePeerName = nil
        activeShortAuthenticationString = nil
        notifyBadgeObserver()
    }

    func notifyBadgeObserver() {
        onSharingBadgeChange?(isSharingBadgeVisible, isViewOnly)
    }

    static func formattedFingerprint(_ publicKey: NoisePublicKey) -> String {
        let hex = publicKey.hexString.uppercased()
        var groups: [Substring] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 4, limitedBy: hex.endIndex) ?? hex.endIndex
            groups.append(hex[index ..< next])
            index = next
        }
        return groups.prefix(8).joined(separator: "-")
    }
}
