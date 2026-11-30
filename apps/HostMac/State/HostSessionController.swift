import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Observation
import RateControl
import Synchronization
import TransportCore

final class WelcomeFrameGate: Sendable {
    private struct GateState {
        var welcomeSent = false
        var waitingForKeyframe = true
        var droppedBeforeWelcome = false
    }

    private let state = Mutex<GateState>(GateState())

    func shouldForwardPacket(isKeyframe: Bool) -> Bool {
        state.withLock { current in
            guard current.welcomeSent else {
                current.droppedBeforeWelcome = true
                return false
            }
            if current.waitingForKeyframe {
                guard isKeyframe else {
                    return false
                }
                current.waitingForKeyframe = false
            }
            return true
        }
    }

    func markWelcomeSent() -> Bool {
        state.withLock { current in
            current.welcomeSent = true
            return current.droppedBeforeWelcome
        }
    }
}

struct ActivePairingOffer: Equatable, Sendable {
    let ticket: PairingTicket
    let mode: PairingChannelMode
    let qrURI: String
    let manualHostAddress: String
    let manualPort: UInt16
    let manualPublicKey: String
    let manualPreSharedKey: String
    var pendingManualSAS: String?
}

struct PendingManualSASWaiter {
    let ticketID: Data
    let attemptID: UUID
    let continuation: CheckedContinuation<Bool, Never>
}

@MainActor
@Observable
final class HostSessionController {
    let captureCoordinator: CaptureSessionCoordinator
    let inputEngine: InputEngine

    private(set) var server: HostQuicServer?
    private(set) var hostPublicKey: NoisePublicKey?

    let peerStore: any PeerStore
    let accessibilityChecker: any AccessibilityPermissionChecking
    let screenRecordingChecker: any ScreenRecordingPermissionChecking
    let displayBoundsResolver: @Sendable (UInt32) -> DisplayBounds
    let lanAddressResolver: @Sendable () -> String?
    let hostDisplayName: String
    let enableBonjour: Bool
    let clock: HostQuicServer.Clock
    let identityStore: HostIdentityStore?

    var manualSASWaiter: PendingManualSASWaiter?
    var cancelledManualSASAttempts: Set<UUID> = []
    var inputPolicyEpoch: UInt64 = 0
    var inputPolicyTask: Task<Void, Never>?
    var onSharingBadgeChange: ((Bool, Bool) -> Void)?

    var isHosting = false
    var listeningPort: UInt16?
    var isSharingBadgeVisible = false
    var isCaptureActive = false
    var isViewOnly = false
    var isForcedViewOnly = false
    var accessibilityBannerMessage: String?
    var screenRecordingBannerMessage: String?
    var activeSessionID: UUID?
    var activeSessionHasDisplayBounds = false
    var activeSessionWelcomeSent = false
    var activePeerPublicKey: NoisePublicKey?
    var activePeerName: String?
    var activeShortAuthenticationString: String?
    var pairedPeers: [PairedPeer] = []
    var activePairingOffer: ActivePairingOffer?
    var lastErrorMessage: String?

    init(
        hostStaticKey: NoisePrivateKey? = nil,
        identityStore: HostIdentityStore? = nil,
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
        lanAddressResolver: @escaping @Sendable ()
            -> String? = { HostNetworkAddressResolver.preferredLANIPv4Address() },
        clock: @escaping HostQuicServer.Clock = { Int64(Date().timeIntervalSince1970) }
    ) {
        self.peerStore = peerStore
        self.accessibilityChecker = accessibilityChecker
        self.screenRecordingChecker = screenRecordingChecker
        self.displayBoundsResolver = displayBoundsResolver
        self.lanAddressResolver = lanAddressResolver
        hostDisplayName = hostName
        self.enableBonjour = enableBonjour
        self.clock = clock
        self.identityStore = identityStore
        captureCoordinator = CaptureSessionCoordinator(captureSource: captureSource, encoderFactory: encoderFactory)
        inputEngine = InputEngine(injector: inputInjector, permissionChecker: accessibilityChecker)

        if let hostStaticKey {
            installServer(with: hostStaticKey)
        } else if let identityStore {
            do {
                let loadedKey = try identityStore.loadOrCreateStaticKey()
                installServer(with: loadedKey)
            } catch {
                lastErrorMessage = "Failed to load persisted host identity from Keychain. Retry Start Hosting."
            }
        } else {
            installServer(with: NoisePrivateKey())
        }
    }

    func setSharingBadgeObserver(_ observer: ((Bool, Bool) -> Void)?) {
        onSharingBadgeChange = observer
        observer?(isSharingBadgeVisible, isViewOnly)
    }

    func startHosting(port: UInt16 = 0) async throws {
        lastErrorMessage = nil
        let activeServer = try ensureServerReady()
        await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: false)
        await installServerCallbacks(on: activeServer)
        let boundPort = try await activeServer.listen(port: port)
        listeningPort = boundPort
        isHosting = true
        pairedPeers = await (try? peerStore.loadPeers()) ?? []
    }

    func stopHosting() async {
        inputPolicyEpoch &+= 1
        await inputPolicyTask?.value
        resolvePendingManualSAS(false)
        await inputEngine.endSession(nil, reason: .stopHosting)
        await captureCoordinator.stop()
        await server?.stop()
        isHosting = false
        listeningPort = nil
        activePairingOffer = nil
        clearActiveSessionState()
    }

    @discardableResult
    func beginPairing(
        mode: PairingChannelMode,
        advertisedHost: String? = nil
    ) async throws -> ActivePairingOffer {
        guard isHosting, let port = listeningPort, let activeServer = server, let publicKey = hostPublicKey else {
            throw NetworkAdapterError.connectionClosed
        }
        guard let resolvedHost = advertisedHost ?? lanAddressResolver(), !resolvedHost.isEmpty else {
            lastErrorMessage = "No reachable LAN IPv4 address is available for pairing."
            throw TransportError.noAvailableRoutes
        }
        lastErrorMessage = nil
        resolvePendingManualSAS(false)
        let ticket = await activeServer.beginPairing(mode: mode)
        let endpoint = try TransportRoute.parse("lan://\(resolvedHost):\(port)")
        let payload = try PairingPayload(
            hostPublicKey: publicKey,
            preSharedKey: ticket.preSharedKey,
            expiresAtUnixSeconds: ticket.expiresAtUnixSeconds,
            endpoints: [endpoint.canonicalString],
            hostName: hostDisplayName
        )
        let offer = ActivePairingOffer(
            ticket: ticket,
            mode: mode,
            qrURI: payload.encodeURI(),
            manualHostAddress: resolvedHost,
            manualPort: port,
            manualPublicKey: publicKey.base64URLString,
            manualPreSharedKey: ticket.preSharedKey.base64URLString,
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
        notifyBadgeObserver()
        await enqueueInputPolicyUpdate { [weak self] epoch in
            guard let self else {
                return
            }
            await self.applyInteractivePolicy(
                enabled: !enabled,
                epoch: epoch,
                releaseReason: enabled ? .viewOnlyEnabled : nil,
                notifyClient: true
            )
        }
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
            let revokedSessionID = activeSessionID
            clearActiveSessionState()
            await inputEngine.endSession(revokedSessionID, reason: .revocation)
            await captureCoordinator.stop(ownerID: revokedSessionID)
        }
        if let activeServer = server {
            try await activeServer.revokePeer(publicKey: publicKey)
        } else {
            try await peerStore.revokePeer(publicKey: publicKey)
        }
        pairedPeers = await (try? peerStore.loadPeers()) ?? []
    }

    private func installServer(with staticKey: NoisePrivateKey) {
        hostPublicKey = staticKey.publicKey
        server = HostQuicServer(
            hostStaticKey: staticKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(
                hostName: hostDisplayName,
                defaultInputEnabled: true,
                enableBonjour: enableBonjour
            ),
            clock: clock
        )
    }

    private func ensureServerReady() throws(NetworkAdapterError) -> HostQuicServer {
        if let existing = server {
            return existing
        }
        guard let identityStore else {
            throw .peerPersistenceFailed("Host identity store is unavailable")
        }
        do {
            let staticKey = try identityStore.loadOrCreateStaticKey()
            installServer(with: staticKey)
            guard let initialized = server else {
                throw NetworkAdapterError.peerPersistenceFailed("Failed to initialize HostQuicServer")
            }
            return initialized
        } catch let adapterError as NetworkAdapterError {
            lastErrorMessage = "Failed to load persisted host identity from Keychain. Retry Start Hosting."
            throw adapterError
        } catch {
            lastErrorMessage = "Failed to load persisted host identity from Keychain. Retry Start Hosting."
            throw .peerPersistenceFailed("\(error)")
        }
    }
}
