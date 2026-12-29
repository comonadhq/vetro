import AccessibilityReader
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

@MainActor
@Observable
final class HostSessionController {
    let captureCoordinator: CaptureSessionCoordinator
    let inputEngine: InputEngine
    let unlockPasswordInjector: any HIDEventInjector
    let unlockCoordinator: HostBiometricUnlockCoordinator
    let approvalDesk: HostApprovalDesk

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
    let microphoneDevice: HostMicrophoneDevice?
    let accessibilityReader: AccessibilityReader
    let gestureShortcutReader: any SymbolicHotKeyReading
    let identityStore: HostIdentityStore?
    let localProtocolFeatures: ProtocolFeatureSet
    let onlyThisDisplay: OnlyThisDisplayDriver?
    let blackScreens: HostBlackScreens?
    let pairingRegistry = PairingRegistry()

    var productivity: HostProductivityState
    var power: HostPowerState
    var care: HostCareState
    var remoteUpdate: HostRemoteUpdateState
    var biometricUnlock: HostBiometricUnlockState
    var windows: HostWindows
    var approvalTest = HostApprovalTest.notSent
    var agentHook: HostAgentHookState
    var ask: HostAskState
    var alerts = HostAlertState(services: .inMemory())
    @ObservationIgnored var macPromptFinder: any MacPromptFinding = NoMacPrompts()
    @ObservationIgnored var fieldLeave = HostFieldLeave()
    @ObservationIgnored var makeAlertSeal: (NoisePublicKey) -> ApprovalAlertSeal? = { _ in nil }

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
    @ObservationIgnored var teardownStepCap: Duration = .milliseconds(150)
    @ObservationIgnored var pairingOfferEpoch: UInt64 = 0
    @ObservationIgnored var pendingPairingInvalidationTask: Task<Void, Never>?
    @ObservationIgnored var pendingPairingInvalidationToken: UUID?
    @ObservationIgnored var tailnetRelayServer: HostQuicServer?
    @ObservationIgnored var remoteSetupWatch: Task<Void, Never>?
    @ObservationIgnored var signInApprovalExpiry: Task<Void, Never>?
    @ObservationIgnored var tailscalePolicyInstallTask: Task<InstalledTailscalePeerPolicy?, Never>?
    var onSharingBadgeChange: ((Bool, Bool) -> Void)?

    @ObservationIgnored var sharingPassTask: Task<Void, Never>?
    @ObservationIgnored var needsAnotherSharingPass = false
    @ObservationIgnored var sharingRetryTask: Task<Void, Never>?
    @ObservationIgnored var sharingRetryDelay: Duration = .seconds(10)
    @ObservationIgnored var addressCheckDelay: Duration = .seconds(5)
    @ObservationIgnored var sharingNetworkTask: Task<Void, Never>?

    var sharing: HostSharingState
    var isHosting = false
    var listeningPort: UInt16?
    var tailscaleRoute: TransportRoute?
    var tailscaleStableNodeID: TailnetStableNodeID?
    var tailscaleSignerLoginName: String?
    var tailscaleStatusSummary = "Unavailable"
    var remoteSetup = HostRemoteSetupState()
    var signInApproval = HostSignInApproval()
    var tailscalePeerPolicy: TailscalePeerPolicy?
    var desiredTailscalePeerPolicy: TailscalePeerPolicy?
    var desiredTailscalePolicyGeneration: UInt64 = 0
    var confirmedTailscalePolicyGeneration: UInt64 = 0
    var allowsOtherTailnetPeers = false
    var tailscalePolicyMode: TailscalePeerPolicyMode = .allowedLogins
    var tailscalePolicyFilterText = ""
    var cloudflareState = HostCloudflareState()
    var activeTransportKind: PeerTransportKind = .localNetwork
    var isSharingBadgeVisible = false
    var isCaptureActive = false
    @ObservationIgnored let interactivePolicyAllowedMirror = InteractivePolicyMirror()
    var isViewOnly = false {
        didSet { applyInteractivePolicy() }
    }

    var isForcedViewOnly = false {
        didSet { applyInteractivePolicy() }
    }

    var keyProblem: HostErrorNotice?
    @ObservationIgnored var answers = SessionAnswers()
    var accessibilityPermission: HostPermissionStatus = .unchecked
    var screenRecordingPermission: HostPermissionStatus = .unchecked
    var gestureShortcutCheckResult: HostGestureShortcutCheckResult = .unchecked
    var isGestureShortcutWarningDismissed = false
    var activeSessionID: UUID? {
        didSet {
            if activeSessionID != nil { ask.services.closeDesktop() }
            ask.services.shortcut.update(on: self)
        }
    }

    var history = NotificationHistory()
    var activeSessionWelcomeSent = false {
        didSet {
            if oldValue != activeSessionWelcomeSent {
                history.record(activeSessionWelcomeSent ? .connected : .disconnected)
            }
        }
    }

    var surfaceState = HostDisplaySurfaceState()
    var activePeerPublicKey: NoisePublicKey?
    var activePeerName: String?
    var activeShortAuthenticationString: String?
    var pairedPeers: [PairedPeer] = []
    var activePairingOffer: ActivePairingOffer?
    var pairingOfferRenewalCount: UInt64 = 0
    var hasPairedNewDevice = false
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
        sharingSettings: HostSharingSettings = .inMemory(),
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
        unlockServices: HostUnlockServices = HostUnlockServices(),
        agentHookServices: HostAgentHookServices = .temporary(),
        askServices: HostAskServices = .inMemory(),
        remoteUpdateDriver: (any HostRemoteUpdateDriving)? = nil,
        remoteUpdateRelaunchDefaults: UserDefaults? = nil,
        localProtocolFeatures: ProtocolFeatureSet = .v1Baseline,
        onlyThisDisplay: OnlyThisDisplayDriver? = nil,
        blackScreens: HostBlackScreensServices? = nil,
        openURL: @escaping @MainActor (URL) -> Void = { _ in }
    ) {
        self.peerStore = peerStore
        self.revokeMarkStore = Self.resolveRevokeMarkStore(revokeMarkStore, peerStore: peerStore)
        self.accessibilityChecker = accessibilityChecker
        self.accessibilityObserver = accessibilityObserver ?? SystemAccessibilityPermissionObserver()
        self.screenRecordingChecker = screenRecordingChecker
        (self.displayBoundsResolver, self.displayVendorNumber) = (displayBoundsResolver, displayVendorNumber)
        self.virtualDisplayManager = virtualDisplayManager
        self.lanAddressResolver = lanAddressResolver
        self.wakeMACResolver = Self.resolveWakeMACResolver(wakeMACResolver, enableBonjour: enableBonjour)
        (self.tailnetPeerVerifier, self.hostTailnet) = (tailnetPeerVerifier, hostTailnet)
        sharing = HostSharingState(settings: sharingSettings)
        self.tailnetSettings = tailnetSettings
        self.openURL = openURL
        (self.tailscalePeerPolicy, desiredTailscalePeerPolicy) = (tailscalePeerPolicy, tailscalePeerPolicy)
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
        productivity = HostProductivityState(services: productivityServices)
        frontmostAppObserver = productivityServices.frontmostAppObserver ?? SystemFrontmostApplicationObserver()
        microphoneDevice = productivityServices.microphone
        accessibilityReader = Self.makeAccessibilityReader(productivityServices, enableBonjour)
        windows = HostWindows(services: productivityServices.windows)
        gestureShortcutReader = Self.resolveShortcutReader(productivityServices, enableBonjour: enableBonjour)
        let resolvedPower = HostPowerState(services: powerServices, enableBonjour: enableBonjour)
        power = resolvedPower
        care = HostCareState(services: careServices, enableBonjour: enableBonjour)
        unlockPasswordInjector = inputInjector
        let unlock = Self.makeUnlock(unlockServices, enableBonjour, clock, resolvedPower)
        (unlockCoordinator, approvalDesk, biometricUnlock) = (unlock.coordinator, unlock.desk, unlock.state)
        (agentHook, ask) = (HostAgentHookState(services: agentHookServices), HostAskState(services: askServices))
        remoteUpdate = Self.makeRemoteUpdateState(remoteUpdateDriver, remoteUpdateRelaunchDefaults)
        (self.identityStore, self.onlyThisDisplay) = (identityStore, onlyThisDisplay)
        self.localProtocolFeatures = Self.offeredFeatures(
            localProtocolFeatures, onlyThisDisplay, blackScreens, microphoneDevice
        )
        (captureCoordinator, self.blackScreens) = Self.makeCapture(captureSource, encoderFactory, blackScreens)
        inputEngine = InputEngine(
            injector: inputInjector,
            permissionChecker: accessibilityChecker,
            sessionSecurityChecker: HostPowerInputSecurityChecker(powerControlPort: resolvedPower.powerControlPort),
            readers: productivityServices.screenReaders(windowGeometryChecker, readsThisMac: enableBonjour),
            enableNativeMagnifyEvents: enableNativeMagnifyEvents
        )
        finishInitialization(hostStaticKey: hostStaticKey, identityStore: identityStore)
    }
}

private struct UnlockParts {
    let coordinator: HostBiometricUnlockCoordinator
    let desk: HostApprovalDesk
    let state: HostBiometricUnlockState
}

extension HostSessionController {
    private static func makeUnlock(
        _ services: HostUnlockServices,
        _ enableBonjour: Bool,
        _ clock: @escaping HostQuicServer.Clock,
        _ power: HostPowerState
    ) -> UnlockParts {
        let coordinator = HostBiometricUnlockCoordinator(services: services, enableBonjour: enableBonjour, clock: clock)
        let unlock = HostBiometricUnlockState(coordinator: coordinator, isScreenLocked: power.isLocked)
        return UnlockParts(coordinator: coordinator, desk: HostApprovalDesk(services: services), state: unlock)
    }

    private static func makeRemoteUpdateState(
        _ driver: (any HostRemoteUpdateDriving)?,
        _ defaults: UserDefaults?
    ) -> HostRemoteUpdateState {
        HostRemoteUpdateState(driver: driver, relaunchResumeDefaults: defaults)
    }

    private static func resolveRevokeMarkStore(
        _ explicit: (any RevokeMarkStore)?,
        peerStore: any PeerStore
    ) -> any RevokeMarkStore {
        explicit ?? ((peerStore as? KeychainPeerStore)?.makeDefaultRevokeMarkStore() ?? InMemoryRevokeMarkStore())
    }

    private static func resolveWakeMACResolver(
        _ explicit: (@Sendable () -> [MACAddress])?,
        enableBonjour: Bool
    ) -> @Sendable () -> [MACAddress] {
        if let explicit {
            return explicit
        }
        if enableBonjour {
            return { HostNetworkAddressResolver.preferredWakeMACAddresses() }
        }
        return { [] }
    }

    private static func resolveShortcutReader(
        _ services: HostProductivityServices,
        enableBonjour: Bool
    ) -> any SymbolicHotKeyReading {
        services.gestureShortcutReader
            ?? (enableBonjour ? SystemSymbolicHotKeyReader() : MatchingSymbolicHotKeyReader())
    }

    private func finishInitialization(hostStaticKey: NoisePrivateKey?, identityStore: HostIdentityStore?) {
        syncTailscalePolicyDraft(from: tailscalePeerPolicy)
        isViewOnly = sharing.settings.isViewOnly
        loadSavedCloudflareDraft()
        if let hostStaticKey {
            installServer(with: hostStaticKey)
        } else if let identityStore {
            do {
                let loadedKey = try identityStore.loadOrCreateStaticKey()
                installServer(with: loadedKey)
            } catch {
                noteKeyFailure(error)
            }
        } else {
            installServer(with: NoisePrivateKey())
        }
        followTailnetNodeState()
        installRemoteUpdateCallbacks()
        unlockCoordinator.onAutomaticErase = { [weak self] in self?.syncBiometricUnlockState() }
        startAgentHookIfOn()
    }

    func startHosting(port: UInt16 = 0) async throws {
        lastError = nil
        unlockCoordinator.refreshConfiguredState()
        syncBiometricUnlockState()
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
                lastError = .startFailure(error)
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
        await readPairedDevices()
        guard hostingEpoch == startedEpoch else { return }
        if tailnetSettings.hasStoredSignIn {
            await startTailnetServing(expectedEpoch: startedEpoch)
        }
        await restoreSavedCloudflareTunnelIfConfigured(expectedEpoch: startedEpoch)
        await refreshTailscaleRoute(expectedEpoch: startedEpoch)
    }

    func stopHosting(
        teardownDeadline: ContinuousClock.Instant? = nil,
        stopped: StoppedHostingSnapshot? = nil
    ) async {
        let isBounded = teardownDeadline != nil
        let deadline = teardownDeadline ?? (ContinuousClock.now + .milliseconds(750))
        let stopped = stopped ?? markHostingStopped()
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

    private func noteKeyFailure(_ cause: NetworkAdapterError) {
        keyProblem = .keyFailure(cause)
        lastError = keyProblem
    }

    private func installServer(with staticKey: NoisePrivateKey) {
        keyProblem = nil
        hostPublicKey = staticKey.publicKey
        makeAlertSeal = { try? ApprovalAlertSeal(host: staticKey, client: $0) }
        let extractor = remoteAddressExtractor ??
            { TailscaleAddressClassifier.extractRemoteIPAddress(from: $0.endpoint) }
        let config = HostQuicConfiguration(
            hostName: hostDisplayName,
            defaultInputEnabled: true,
            enableBonjour: enableBonjour
        )
        let initialPolicy = desiredTailscalePeerPolicy
        let arbiter = HostSessionArbiter(
            hostStaticKey: staticKey,
            peerStore: peerStore,
            revokeMarkStore: revokeMarkStore,
            pairingRegistry: pairingRegistry,
            defaultInputEnabled: config.defaultInputEnabled,
            clock: clock,
            tailnetPeerVerifier: tailnetPeerVerifier,
            tailscalePeerPolicy: initialPolicy,
            controlHeartbeatPolicy: controlHeartbeatPolicy,
            localProtocolFeatures: localProtocolFeatures
        )
        sessionArbiter = arbiter
        tailscalePeerPolicy = initialPolicy
        confirmedTailscalePolicyGeneration = desiredTailscalePolicyGeneration
        tailscalePolicyInstallTask = nil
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
            loadSavedCloudflareDraft()
            installServer(with: staticKey)
            guard let initialized = server else {
                throw NetworkAdapterError.peerPersistenceFailed("Failed to initialize HostQuicServer")
            }
            return initialized
        } catch let adapterError as NetworkAdapterError {
            noteKeyFailure(adapterError)
            throw adapterError
        } catch {
            lastError = .identityLoadFailure
            throw .peerPersistenceFailed("\(error)")
        }
    }
}
