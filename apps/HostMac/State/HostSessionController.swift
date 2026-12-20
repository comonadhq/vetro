import CapturePipeline
import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import Network
import NetworkAdapters
import Observation
import RateControl
import Synchronization
import TransportCore
import VirtualDisplayRuntime

struct ManualOfferEndpoint: Equatable, Identifiable, Sendable {
    var id: String {
        value
    }

    let title: String
    let value: String
}

struct PendingManualCodePrompt: Equatable, Sendable {
    let attemptID: UUID
    let code: String
}

enum ManualCodeCheck: Equatable, Sendable {
    case notAsked
    case awaiting(PendingManualCodePrompt)
    case approved(attemptID: UUID)
    case denied
}

struct ActivePairingOffer: Equatable, Sendable {
    let ticket: PairingTicket
    let mode: PairingChannelMode
    let qrURI: String
    let advertisedRoutes: [TransportRoute]
    let tailnetAdvert: TailnetAdvert?
    let manualHostAddress: String
    let manualPort: UInt16
    let manualPublicKey: String
    let manualPreSharedKey: String
    var manualCodeCheck: ManualCodeCheck

    var pendingManualCode: PendingManualCodePrompt? {
        if case let .awaiting(prompt) = manualCodeCheck {
            prompt
        } else {
            nil
        }
    }

    var manualCopyableEndpoints: [ManualOfferEndpoint] {
        guard !advertisedRoutes.isEmpty else {
            return [ManualOfferEndpoint(title: "Address", value: "\(manualHostAddress):\(manualPort)")]
        }
        return advertisedRoutes.map { route in
            let title = switch route {
            case .localNetwork:
                "LAN Address"
            case .tailnet:
                "Tailscale Address"
            case .cloudflareNamedTunnel:
                "Cloudflare Tunnel"
            case .cloudflareQuickTunnel:
                "Quick Tunnel"
            }
            return ManualOfferEndpoint(title: title, value: route.canonicalString)
        }
    }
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

    private(set) var sessionArbiter: HostSessionArbiter?
    private(set) var server: HostQuicServer?
    var dualWebSocketServer: HostDualWebSocketServer?
    private(set) var hostPublicKey: NoisePublicKey?

    let peerStore: any PeerStore
    let revokeMarkStore: any RevokeMarkStore
    let accessibilityChecker: any AccessibilityPermissionChecking
    let accessibilityObserver: any AccessibilityPermissionObserving
    let screenRecordingChecker: any ScreenRecordingPermissionChecking
    let displayBoundsResolver: @Sendable (UInt32) -> DisplayBounds?
    let displayVendorNumber: @Sendable (UInt32) -> UInt32
    let virtualDisplayManager: any VirtualDisplayProviding
    let lanAddressResolver: @Sendable () -> String?
    let wakeMACResolver: @Sendable () -> [MACAddress]
    let tailnetPeerVerifier: (any TailnetPeerVerifier)?
    let hostTailnet: HostTailnet?
    let tailnetSettings: HostTailnetSettings
    let openURL: @MainActor (URL) -> Void
    let remoteAddressExtractor: (@Sendable (NWConnection) -> String?)?
    let cloudflaredSupervisor: CloudflaredSupervisor?
    let cloudflareConfigStore: HostCloudflareConfigStore?
    let cloudflaredSignInProvisioner: (any CloudflaredSignInProvisioning)?
    let cloudflareJWKSFetcher: any CloudflareJWKSFetcher
    let hostDisplayName: String
    let enableBonjour: Bool
    let clock: HostQuicServer.Clock
    let controlHeartbeatPolicy: ControlHeartbeatPolicy
    let tunnelCongestionSampleInterval: Duration
    let remoteSetupClock: any Clock<Duration>
    let audioSource: any SystemAudioSource
    let audioEncoderFactory: @Sendable () throws(CaptureError) -> any OpusPacketEncoding
    let audioForegroundLeaseDuration: Duration
    let audioLeaseClock: any Clock<Duration>
    let downloadsStaging: any DownloadsStaging
    let hostPasteboard: any HostPasteboardAccessing
    let clipboardPollInterval: Duration
    let clipboardClock: any Clock<Duration>
    let frontmostAppObserver: any FrontmostApplicationObserving
    let gestureShortcutReader: any SymbolicHotKeyReading
    let identityStore: HostIdentityStore?
    let localProtocolFeatures: ProtocolFeatureSet
    let pairingRegistry = PairingRegistry()

    var productivity = HostProductivityState()
    var power: HostPowerState
    var care: HostCareState
    var remoteUpdate: HostRemoteUpdateState

    var manualSASWaiter: PendingManualSASWaiter?
    var cancelledManualSASAttempts: Set<UUID> = []
    var quickTunnelApprovalWaiter: PendingQuickTunnelApprovalWaiter?
    var cancelledQuickTunnelApprovalAttempts: Set<UUID> = []
    @ObservationIgnored var cloudflareEpoch: UInt64 = 0
    @ObservationIgnored var cloudflareSignInTask: Task<Void, Never>?
    @ObservationIgnored var cloudflareSignInAttemptID: UUID?
    @ObservationIgnored var cloudflareSignInOwnedStartEpoch: UInt64?
    @ObservationIgnored var cloudflareAccessApplyGeneration: UInt64 = 0
    var inputPolicyEpoch: UInt64 = 0
    var inputPolicyTask: Task<Void, Never>?
    @ObservationIgnored var tunnelCongestionTask: Task<Void, Never>?
    @ObservationIgnored var hostingEpoch: UInt64 = 0
    @ObservationIgnored var hostingStopTask: Task<Void, Never>?
    @ObservationIgnored var hostingStopToken: UUID?
    @ObservationIgnored var tailnetRelayServer: HostQuicServer?
    @ObservationIgnored var remoteSetupWatch: Task<Void, Never>?
    @ObservationIgnored var signInApprovalExpiry: Task<Void, Never>?
    var onSharingBadgeChange: ((Bool, Bool) -> Void)?

    var isHosting = false
    var listeningPort: UInt16?
    var tailscaleRoute: TransportRoute?
    var tailscaleStableNodeID: TailnetStableNodeID?
    var tailscaleSignerLoginName: String?
    var tailscaleStatusSummary = "Unavailable"
    var remoteSetup = HostRemoteSetupState()
    var signInApproval = HostSignInApproval()
    var tailscalePeerPolicy: TailscalePeerPolicy?
    var allowsOtherTailnetPeers = false
    var tailscalePolicyMode: TailscalePeerPolicyMode = .allowedLogins
    var tailscalePolicyFilterText = ""
    var cloudflareState = HostCloudflareState()
    var activeTransportKind: PeerTransportKind = .localNetwork
    var isSharingBadgeVisible = false
    var isCaptureActive = false
    @ObservationIgnored let interactivePolicyAllowedMirror = InteractivePolicyMirror()
    var isViewOnly = false {
        didSet {
            interactivePolicyAllowedMirror.setAllowed(!isViewOnly && !isForcedViewOnly)
        }
    }

    var isForcedViewOnly = false {
        didSet {
            interactivePolicyAllowedMirror.setAllowed(!isViewOnly && !isForcedViewOnly)
        }
    }

    var accessibilityPermission: HostPermissionStatus = .unchecked
    var screenRecordingPermission: HostPermissionStatus = .unchecked
    var gestureShortcutCheckResult: HostGestureShortcutCheckResult = .unchecked
    var isGestureShortcutWarningDismissed = false
    var activeSessionID: UUID?
    var activeSessionWelcomeSent = false
    var surfaceState = HostDisplaySurfaceState()
    var activePeerPublicKey: NoisePublicKey?
    var activePeerName: String?
    var activeShortAuthenticationString: String?
    var pairedPeers: [PairedPeer] = []
    var activePairingOffer: ActivePairingOffer?
    var lastError: HostErrorNotice?

    init(
        hostStaticKey: NoisePrivateKey? = nil,
        identityStore: HostIdentityStore? = nil,
        hostName: String = Host.current().localizedName ?? "Vetro for Mac",
        enableBonjour: Bool = true,
        peerStore: any PeerStore = KeychainPeerStore(),
        revokeMarkStore: (any RevokeMarkStore)? = nil,
        captureSource: any DisplayCaptureSource = ScreenCaptureKitSource(),
        audioSource: (any SystemAudioSource)? = nil,
        audioEncoderFactory: @escaping @Sendable () throws(CaptureError) -> any OpusPacketEncoding = {
            try AudioToolboxOpusEncoder()
        },
        audioForegroundLeaseDuration: Duration = .seconds(4),
        audioLeaseClock: any Clock<Duration> = ContinuousClock(),
        downloadsStaging: (any DownloadsStaging)? = nil,
        encoderFactory: @escaping CaptureSessionCoordinator.EncoderFactory = { config throws(CaptureError) in
            try VideoToolboxEncoder(configuration: config)
        },
        inputInjector: any HIDEventInjector = CGEventInjector(),
        enableNativeMagnifyEvents: Bool = false,
        accessibilityChecker: any AccessibilityPermissionChecking = SystemAccessibilityPermissionChecker(),
        accessibilityObserver: (any AccessibilityPermissionObserving)? = nil,
        screenRecordingChecker: any ScreenRecordingPermissionChecking = SystemScreenRecordingPermissionChecker(),
        displayBoundsResolver: @escaping @Sendable (UInt32) -> DisplayBounds? = { DisplayBounds.resolveForDisplay($0) },
        displayVendorNumber: @escaping @Sendable (UInt32) -> UInt32 = { CGDisplayVendorNumber($0) },
        virtualDisplayManager: any VirtualDisplayProviding = PhysicalDisplayOnly(),
        windowGeometryChecker: (any LiveWindowGeometryChecking)? = SystemWindowGeometryChecker(),
        lanAddressResolver: @escaping @Sendable ()
            -> String? = { HostNetworkAddressResolver.preferredLANIPv4Address() },
        wakeMACResolver: (@Sendable () -> [MACAddress])? = nil,
        tailnetPeerVerifier: (any TailnetPeerVerifier)? = nil,
        hostTailnet: HostTailnet? = nil,
        tailnetSettings: HostTailnetSettings,
        tailscalePeerPolicy: TailscalePeerPolicy? = nil,
        remoteAddressExtractor: (@Sendable (NWConnection) -> String?)? = nil,
        cloudflaredSupervisor: CloudflaredSupervisor? = nil,
        cloudflareConfigStore: HostCloudflareConfigStore? = nil,
        cloudflaredSignInProvisioner: (any CloudflaredSignInProvisioning)? = nil,
        cloudflareJWKSFetcher: any CloudflareJWKSFetcher = URLSessionCloudflareJWKSFetcher(),
        clock: @escaping HostQuicServer.Clock = { Int64(Date().timeIntervalSince1970) },
        controlHeartbeatPolicy: ControlHeartbeatPolicy = .default,
        tunnelCongestionSampleInterval: Duration = .milliseconds(250),
        remoteSetupClock: any Clock<Duration> = ContinuousClock(),
        productivityServices: HostProductivityServices = HostProductivityServices(),
        powerServices: HostPowerServices = HostPowerServices(),
        careServices: HostCareServices = HostCareServices(),
        remoteUpdateDriver: (any HostRemoteUpdateDriving)? = nil,
        remoteUpdateRelaunchDefaults: UserDefaults? = nil,
        localProtocolFeatures: ProtocolFeatureSet = .v1Baseline,
        openURL: @escaping @MainActor (URL) -> Void = { _ in }
    ) {
        self.peerStore = peerStore
        self.revokeMarkStore = revokeMarkStore
            ?? ((peerStore as? KeychainPeerStore)?.makeDefaultRevokeMarkStore() ?? InMemoryRevokeMarkStore())
        self.accessibilityChecker = accessibilityChecker
        self.accessibilityObserver = accessibilityObserver ?? SystemAccessibilityPermissionObserver()
        self.screenRecordingChecker = screenRecordingChecker
        self.displayBoundsResolver = displayBoundsResolver
        self.displayVendorNumber = displayVendorNumber
        self.virtualDisplayManager = virtualDisplayManager
        self.lanAddressResolver = lanAddressResolver
        if let wakeMACResolver {
            self.wakeMACResolver = wakeMACResolver
        } else if enableBonjour {
            self.wakeMACResolver = { HostNetworkAddressResolver.preferredWakeMACAddresses() }
        } else {
            self.wakeMACResolver = { [] }
        }
        self.tailnetPeerVerifier = tailnetPeerVerifier
        self.hostTailnet = hostTailnet
        self.tailnetSettings = tailnetSettings
        self.openURL = openURL
        self.tailscalePeerPolicy = tailscalePeerPolicy
        self.remoteAddressExtractor = remoteAddressExtractor
        self.cloudflaredSupervisor = cloudflaredSupervisor
        self.cloudflareConfigStore = cloudflareConfigStore
        self.cloudflaredSignInProvisioner = cloudflaredSignInProvisioner
        self.cloudflareJWKSFetcher = cloudflareJWKSFetcher
        hostDisplayName = hostName
        self.enableBonjour = enableBonjour
        self.clock = clock
        self.controlHeartbeatPolicy = controlHeartbeatPolicy
        self.tunnelCongestionSampleInterval = tunnelCongestionSampleInterval
        self.remoteSetupClock = remoteSetupClock
        self.audioSource = audioSource ?? ScreenCaptureKitAudioSource()
        self.audioEncoderFactory = audioEncoderFactory
        self.audioForegroundLeaseDuration = audioForegroundLeaseDuration
        self.audioLeaseClock = audioLeaseClock
        self.downloadsStaging = downloadsStaging ?? LocalDownloadsStaging()
        hostPasteboard = productivityServices.pasteboard ?? SystemHostPasteboard()
        clipboardPollInterval = productivityServices.clipboardPollInterval
        clipboardClock = productivityServices.clipboardClock
        frontmostAppObserver = productivityServices.frontmostAppObserver ?? SystemFrontmostApplicationObserver()
        gestureShortcutReader = productivityServices.gestureShortcutReader
            ?? (enableBonjour ? SystemSymbolicHotKeyReader() : MatchingSymbolicHotKeyReader())
        power = HostPowerState(services: powerServices, enableBonjour: enableBonjour)
        care = HostCareState(services: careServices, enableBonjour: enableBonjour)
        remoteUpdate = HostRemoteUpdateState(
            driver: remoteUpdateDriver,
            relaunchResumeDefaults: remoteUpdateRelaunchDefaults
        )
        self.identityStore = identityStore
        self.localProtocolFeatures = localProtocolFeatures
        captureCoordinator = CaptureSessionCoordinator(captureSource: captureSource, encoderFactory: encoderFactory)
        inputEngine = InputEngine(
            injector: inputInjector,
            permissionChecker: accessibilityChecker,
            liveWindowChecker: windowGeometryChecker,
            enableNativeMagnifyEvents: enableNativeMagnifyEvents
        )
        finishInitialization(hostStaticKey: hostStaticKey, identityStore: identityStore)
    }

    private func finishInitialization(hostStaticKey: NoisePrivateKey?, identityStore: HostIdentityStore?) {
        syncTailscalePolicyDraft(from: tailscalePeerPolicy)
        loadSavedCloudflareDraft()
        if let hostStaticKey {
            installServer(with: hostStaticKey)
        } else if let identityStore {
            do {
                let loadedKey = try identityStore.loadOrCreateStaticKey()
                installServer(with: loadedKey)
            } catch {
                lastError = .identityLoadFailure
            }
        } else {
            installServer(with: NoisePrivateKey())
        }
        followTailnetNodeState()
        installRemoteUpdateCallbacks()
    }

    func startHosting(port: UInt16 = 0) async throws {
        lastError = nil
        hostingEpoch &+= 1
        let startedEpoch = hostingEpoch
        while let pendingStop = hostingStopTask {
            await pendingStop.value
            guard hostingEpoch == startedEpoch else { return }
        }
        let activeServer = try ensureServerReady()
        await applyExplicitPermissionCheck(releaseHeldInputsOnLoss: false)
        guard hostingEpoch == startedEpoch else { return }
        await installServerCallbacks(on: activeServer)
        guard hostingEpoch == startedEpoch else { return }
        let boundPort: UInt16
        do {
            boundPort = try await activeServer.listen(port: port)
        } catch {
            if hostingEpoch == startedEpoch {
                lastError = HostErrorNotice(area: .hosting, message: "Vetro could not start hosting: \(error)")
            }
            throw error
        }
        guard hostingEpoch == startedEpoch else {
            await activeServer.stop()
            return
        }
        listeningPort = boundPort
        isHosting = true
        guard await startHostingObservers(expectedEpoch: startedEpoch) else { return }
        let latestPeers = await (try? peerStore.loadPeers()) ?? []
        guard hostingEpoch == startedEpoch else { return }
        pairedPeers = latestPeers
        if tailnetSettings.hasStoredSignIn {
            await startTailnetServing(expectedEpoch: startedEpoch)
        }
        await restoreSavedCloudflareTunnelIfConfigured(expectedEpoch: startedEpoch)
        await refreshTailscaleRoute(expectedEpoch: startedEpoch)
    }

    func stopHosting(teardownDeadline: ContinuousClock.Instant? = nil) async {
        let isBounded = teardownDeadline != nil
        let deadline = teardownDeadline ?? (ContinuousClock.now + .milliseconds(750))
        let stopped = markHostingStopped()
        let stopToken = UUID()
        let previousStop = hostingStopTask
        let stopTask = Task { @MainActor in
            defer {
                if hostingStopToken == stopToken {
                    hostingStopToken = nil
                    hostingStopTask = nil
                }
            }
            await awaitPriorHostingStop(previousStop, deadline: isBounded ? deadline : nil)
            await finishHostingStop(stopped, deadline: deadline, boundFullShutdown: isBounded)
            let tailnetStop = Task { @MainActor in await stopTailnetServing() }
            await awaitPriorHostingStop(tailnetStop, deadline: isBounded ? deadline : nil)
        }
        hostingStopToken = stopToken
        hostingStopTask = stopTask
        await awaitPriorHostingStop(stopTask, deadline: isBounded ? deadline : nil)
    }
}

extension HostSessionController {
    @discardableResult
    func beginPairing(
        mode: PairingChannelMode,
        advertisedHost: String? = nil
    ) async throws -> ActivePairingOffer {
        guard isHosting, let port = listeningPort, let activeServer = server, let publicKey = hostPublicKey else {
            throw NetworkAdapterError.connectionClosed
        }
        let startEpoch = hostingEpoch
        if advertisedHost == nil, tailscaleRoute == nil {
            await refreshTailscaleRoute(expectedEpoch: startEpoch)
            guard isHosting, hostingEpoch == startEpoch else {
                throw NetworkAdapterError.connectionClosed
            }
        }
        let routes = try buildPairingRoutes(advertisedHost: advertisedHost, port: port)
        let advert = tailnetAdvert
        guard let primaryAddress = manualAddress(from: routes, fallback: advertisedHost) else {
            throw TransportError.noAvailableRoutes
        }
        resolvePendingManualSAS(false)
        let ticket = await activeServer.beginPairing(mode: mode)
        await pairingRegistry.purgeExpired(nowUnixSeconds: clock())
        guard isHosting, hostingEpoch == startEpoch else {
            throw NetworkAdapterError.connectionClosed
        }
        let wakeMACStrings = localProtocolFeatures.contains(.wakeOnLAN)
            ? resolvedWakeMACAddresses().map(\.canonicalString)
            : []
        let payload = try PairingPayload(
            hostPublicKey: publicKey,
            preSharedKey: ticket.preSharedKey,
            expiresAtUnixSeconds: ticket.expiresAtUnixSeconds,
            endpoints: routes.map(\.canonicalString),
            hostName: hostDisplayName,
            stableNodeID: advert?.stableNodeID.rawValue,
            signerLoginName: advert?.signerLoginName,
            wakeMACAddresses: wakeMACStrings
        )
        let offer = ActivePairingOffer(
            ticket: ticket,
            mode: mode,
            qrURI: payload.encodeURI(),
            advertisedRoutes: routes,
            tailnetAdvert: advert,
            manualHostAddress: primaryAddress,
            manualPort: port,
            manualPublicKey: publicKey.base64URLString,
            manualPreSharedKey: ticket.preSharedKey.base64URLString,
            manualCodeCheck: .notAsked
        )
        activePairingOffer = offer
        return offer
    }

    private func installServer(with staticKey: NoisePrivateKey) {
        hostPublicKey = staticKey.publicKey
        let extractor = remoteAddressExtractor ??
            { TailscaleAddressClassifier.extractRemoteIPAddress(from: $0.endpoint) }
        let config = HostQuicConfiguration(
            hostName: hostDisplayName,
            defaultInputEnabled: true,
            enableBonjour: enableBonjour
        )
        let arbiter = HostSessionArbiter(
            hostStaticKey: staticKey,
            peerStore: peerStore,
            revokeMarkStore: revokeMarkStore,
            pairingRegistry: pairingRegistry,
            defaultInputEnabled: config.defaultInputEnabled,
            clock: clock,
            tailnetPeerVerifier: tailnetPeerVerifier,
            tailscalePeerPolicy: tailscalePeerPolicy,
            controlHeartbeatPolicy: controlHeartbeatPolicy,
            localProtocolFeatures: localProtocolFeatures
        )
        sessionArbiter = arbiter
        server = HostQuicServer(arbiter: arbiter, configuration: config, remoteAddressExtractor: extractor)
    }

    func ensureServerReady() throws(NetworkAdapterError) -> HostQuicServer {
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
            lastError = .identityLoadFailure
            throw adapterError
        } catch {
            lastError = .identityLoadFailure
            throw .peerPersistenceFailed("\(error)")
        }
    }
}
