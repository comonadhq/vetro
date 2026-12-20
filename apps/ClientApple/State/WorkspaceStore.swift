import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Observation
import SwiftUI
import TransportCore
import UIKit

enum ClientConnectionState: Equatable, Sendable {
    case disconnected
    case pairing(provisionalSAS: String?)
    case connecting(hostName: String)
    case reconnecting(hostName: String)
    case connected(hostName: String, displays: [DisplayDescriptor], hostInputEnabled: Bool)
    case failed(LocalizedStringResource)

    var isConnected: Bool {
        if case .connected = self {
            return true
        }
        return false
    }

    var isReconnecting: Bool {
        if case .reconnecting = self {
            return true
        }
        return false
    }

    var isHostInputEnabled: Bool {
        if case let .connected(_, _, enabled) = self {
            return enabled
        }
        return false
    }
}

enum WorkspaceInputSurfaceMode: String, CaseIterable, Equatable, Sendable {
    case trackpad = "Trackpad"
    case macKeyboard = "Keyboard"

    var localizedTitle: LocalizedStringResource {
        switch self {
        case .trackpad: "Trackpad"
        case .macKeyboard: "Keyboard"
        }
    }
}

enum StoreOperationState: Equatable, Sendable {
    case idle
    case pairing
    case connecting
}

@MainActor
@Observable
final class WorkspaceStore {
    var pairedHosts: [PairedHostRecord] = []
    private(set) var discoveredHosts: [DiscoveredLocalHost] = []
    var deviceGroups: [DeviceGroup] = []
    var selectedGroupID: String?
    var entitlementSnapshot = ClientEntitlementSnapshot.initial()
    var productLoad: StoreProductLoad?
    var upgradePromptReason: UpgradePromptReason?
    var activeHostAccessLevel: HostAccessLevel = .fullControl
    var activeConnectedHostPublicKeyHex: String?
    var activeTransportRoute: TransportRoute?
    var diagnosticHost: PairedHostRecord?
    var diagnosticResults: [RouteDiagnosticResult] = []
    var isRunningConnectionCheck = false
    var failoverStatus: FailoverStatus = .idle
    var connectionState: ClientConnectionState = .disconnected
    var activeDisplayID: UInt32?
    var displayFocusState = ClientDisplayFocusState()
    var touchAndToolbar = ClientTouchAndToolbarState()
    var inputMode: WorkspaceInputSurfaceMode = .trackpad
    var isSceneActive = true
    private(set) var isModalPresented = false
    var isResponderFocused = true
    var lastErrorMessage: LocalizedStringResource?

    var isWorkspaceFocused: Bool {
        isSceneActive
            && !isModalPresented
            && !displayFocusState.isDisplayFocusSheetPresented
            && tailnetSignInSheet == nil
            && isResponderFocused
            && !faceIDLockController.shouldBlockVideoFrames
    }

    var isEffectiveInputEnabled: Bool {
        guard connectionState.isHostInputEnabled,
              activeHostAccessLevel == .fullControl,
              !faceIDLockController.shouldBlockVideoFrames
        else {
            return false
        }
        if let activeHostKey = activeConnectedHostPublicKeyHex {
            guard let host = pairedHosts.first(where: { $0.publicKeyHex == activeHostKey }) else {
                return false
            }
            return accessLevel(for: host) == .fullControl
        }
        return true
    }

    var activeShortAuthenticationString: String?
    var localProtocolFeatures: ProtocolFeatureSet = .v1Baseline

    var cursorState = PredictedCursorState()
    var trackpadEngine = TrackpadGestureEngine()
    var pictureTouchEngine = DirectPictureTouchEngine()
    var physicalPointerTracker = PhysicalPointerButtonTracker()
    var keyboardForwarder = PhysicalKeyboardForwarder()
    let videoRenderer: HardwareVideoRenderer
    let faceIDLockController: FaceIDLockController
    let macUnlockAuthenticator: MacUnlockBiometricAuthenticator
    let privacyCoverCoordinator = WindowPrivacyCoverCoordinator()
    let audioController: ClientAudioController
    let fileDropSender: ClientFileDropSender
    let dictationBackend: any OnDeviceDictationBackend
    let clientPasteboard: any ClientPasteboardAccessing
    let productivityConfig: ClientProductivityConfiguration
    let productivity: ClientProductivityState

    @ObservationIgnored var sessionStateMachine = SessionStateMachine(role: .client, requiresNegotiation: true)
    var activeTransport: (any ClientTransportSession)?
    var receiveLoopTask: Task<Void, Never>?
    @ObservationIgnored var sendQueueTail: Task<Void, Never>?
    @ObservationIgnored var sendQueueGeneration: UInt64 = 0
    @ObservationIgnored var scrollMomentumCoast: ScrollMomentumCoast?
    @ObservationIgnored var scrollMomentumTask: Task<Void, Never>?
    @ObservationIgnored var scrollMomentumGeneration: UInt64 = 0
    @ObservationIgnored var scrollBlockedInputGeneration: UInt64 = 0
    @ObservationIgnored var activeScrollMomentumBeganDispatched = false
    @ObservationIgnored var activeScrollBeganSources: Set<ScrollInputSource> = []
    @ObservationIgnored var dispatchedHeldScancodes: Set<UInt16> = []
    @ObservationIgnored var dispatchedHeldButtons: Set<MouseButton> = []
    @ObservationIgnored var lastDispatchedPointerPosition: (x: Float, y: Float)?
    @ObservationIgnored var lastDispatchedSurfaceRevision: UInt64?
    @ObservationIgnored var pendingSurfaceRequestTask: Task<Void, Never>?
    @ObservationIgnored var pendingSurfaceWriteCompleted = false
    @ObservationIgnored var retiredSurfaceRequestIDs: Set<UUID> = []
    @ObservationIgnored var pendingFailoverVirtualDisplayRequest: VirtualDisplayRequest?
    @ObservationIgnored var entitlementExpiryTask: Task<Void, Never>?
    var pendingConnectAttempt: PendingConnectAttempt?
    var pendingWakeAttempt: PendingWakeAttempt?
    var macUnlockState = ClientMacUnlockState()
    @ObservationIgnored var macUnlockRuntime = ClientMacUnlockRuntime()
    @ObservationIgnored var activeConnectToken: UUID?
    @ObservationIgnored var activeConnectDialTask: Task<(sas: String, route: TransportRoute), Error>?
    @ObservationIgnored var wakeRuntime = WakeOnLANRuntimeState()
    @ObservationIgnored var pendingTransportTeardownsByHost: [String: PendingTransportTeardown] = [:]
    @ObservationIgnored var pendingTransportTeardownGeneration: UInt64 = 0
    @ObservationIgnored var connectionCheckGeneration: UInt64 = 0
    @ObservationIgnored var connectionCheckTask: Task<Void, Never>?
    @ObservationIgnored var failoverGeneration: UInt64 = 0
    @ObservationIgnored var failoverTask: Task<Void, Never>?
    @ObservationIgnored var failoverTargetHost: PairedHostRecord?
    @ObservationIgnored var pendingHostUpdateReconnect: PendingHostUpdateReconnect?
    @ObservationIgnored var lastNetworkPathSnapshot: NetworkPathSnapshot?
    @ObservationIgnored var networkPathTask: Task<Void, Never>?
    var activeSessionToken = UUID()
    var tailnetNodeState: TailnetNodeState = .stopped
    var tailnetStatus: TailnetStatusSnapshot?
    var tailnetRouteTests: [String: TailnetRouteTest] = [:]
    var tailnetCommand: TailnetNodeCommand = .stop
    var tailnetPresence: TailnetAppPresence
    @ObservationIgnored var tailnetBackgroundLeaseCount = 0
    var isRemoteAccessOn: Bool
    private(set) var clientDeviceName: String
    var pendingTailnetPairing: PendingTailnetPairing?
    var tailnetSignInPhase: TailnetSignInPhase = .idle
    var tailnetSignInSheet: TailnetSignInSheet?
    var tailnetSignOutFailure: TailnetSignOutError?
    @ObservationIgnored var tailnetFollowTask: Task<Void, Never>?
    @ObservationIgnored var tailnetPolicyTail: Task<Void, Never>?
    @ObservationIgnored var tailnetRouteTestsInFlight: Set<String> = []
    @ObservationIgnored var hostKeychainTail: Task<Void, Never>?
    @ObservationIgnored var hostKeychainGeneration: UInt64 = 0
    @ObservationIgnored var cloudflareOrphanClearEpoch: [String: UInt64] = [:]
    var surfaceLaunchSheetDismissal = SurfaceLaunchSheetDismissal()
    @ObservationIgnored var surfaceLaunchDrainTask: Task<Void, Never>?
    @ObservationIgnored var surfaceLaunchDrainID: UInt64 = 0
    @ObservationIgnored var inFlightSurfaceLaunchToken: PendingSurfaceConnect?
    @ObservationIgnored var pendingControlCenterPowerRequest: PendingControlCenterPowerRequest?
    @ObservationIgnored var controlCenterPowerTask: Task<Void, Never>?
    @ObservationIgnored var activePowerActionTasks: [UUID: Task<OSSurfacePowerExecutionResult, Never>] = [:]
    @ObservationIgnored var isProtectedDataAvailable: (@MainActor @Sendable () -> Bool)?
    @ObservationIgnored var shortPowerQUICSenderOverride: ShortPowerActionClient.QUICPowerActionSender?
    @ObservationIgnored var shortPowerDualWSSSenderOverride: ShortPowerActionClient.DualWSSPowerActionSender?

    let widgetSnapshotStore: WidgetSnapshotStore
    let onReloadWidgetTimelines: @Sendable () -> Void
    let surfaceLaunchCoordinator: OSSurfaceLaunchCoordinator
    let hostStore: PairedHostStore
    let identityStore: ClientIdentityStore
    let groupStore: DeviceGroupStore
    let cloudflareAuthStore: CloudflareAuthStore
    let cloudflareWebSignIn: any CloudflareAccessWebSignInProviding
    let entitlementAdapter: StoreKitEntitlementAdapter
    let pairingAdapter = QRScannerAdapter()
    let transportFactory: QRScannerAdapter.TransportFactory
    let connectionCheckProber: ConnectionCheckEngine.QUICRouteProber?
    let dualWSSCheckProber: ConnectionCheckEngine.DualWSSRouteProber?
    let bonjourCheckProber: ClientRouteDialer.BonjourRouteProber?
    let dualWSSEndpointResolver: DualWSSEndpointResolver
    let hostAddressResolver: ConnectionCheckEngine.HostAddressResolver
    let tailnetDialEndpoint: TailnetDialEndpointResolver
    let clientTailnet: ClientTailnet?
    let tailnetSettings: ClientTailnetSettings
    let networkPathMonitor: (any NetworkPathMonitoring)?
    let failoverConfig: FailoverConfiguration
    let surfaceRequestTimeout: Duration
    let clock: @Sendable () -> Int64
    private let enableBonjour: Bool
    private var bonjourBrowser: BonjourDiscoveryBrowser?
    var operationState: StoreOperationState = .idle

    init(
        hostStore: PairedHostStore = PairedHostStore(),
        identityStore: ClientIdentityStore = ClientIdentityStore(),
        groupStore: DeviceGroupStore = DeviceGroupStore(),
        cloudflareAuthStore: CloudflareAuthStore = CloudflareAuthStore(),
        cloudflareWebSignIn: any CloudflareAccessWebSignInProviding = SystemCloudflareWebSignIn(),
        entitlementAdapter: StoreKitEntitlementAdapter = StoreKitEntitlementAdapter(),
        videoRenderer: HardwareVideoRenderer = HardwareVideoRenderer(),
        faceIDLockController: FaceIDLockController? = nil,
        macUnlockAuthenticator: MacUnlockBiometricAuthenticator = MacUnlockBiometricAuthenticator(),
        enableBonjour: Bool = true,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) },
        transportFactory: @escaping QRScannerAdapter.TransportFactory = {
            LiveClientTransportSession(clientStaticKey: $0)
        },
        connectionCheckProber: ConnectionCheckEngine.QUICRouteProber? = nil,
        dualWSSCheckProber: ConnectionCheckEngine.DualWSSRouteProber? = nil,
        bonjourCheckProber: ClientRouteDialer.BonjourRouteProber? = nil,
        dualWSSEndpointResolver: @escaping DualWSSEndpointResolver = { route, auth throws(NetworkAdapterError) in
            try DualWebSocketEndpoint(route: route, auth: auth)
        },
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: TailnetDialEndpointResolver? = nil,
        clientTailnet: ClientTailnet? = nil,
        tailnetSettings: ClientTailnetSettings = ClientTailnetSettings(),
        networkPathMonitor: (any NetworkPathMonitoring)? = SystemNetworkPathMonitor(),
        failoverConfig: FailoverConfiguration = .default,
        surfaceRequestTimeout: Duration = .seconds(5),
        audioController: ClientAudioController = ClientAudioController(),
        productivityConfig: ClientProductivityConfiguration? = nil,
        widgetSnapshotStore: WidgetSnapshotStore? = nil,
        onReloadWidgetTimelines: (@Sendable () -> Void)? = nil,
        initialSceneActive: Bool = true
    ) {
        isSceneActive = initialSceneActive
        tailnetPresence = initialSceneActive ? .foreground : .background
        let resolvedLockController = faceIDLockController
            ?? FaceIDLockController(initialSceneState: initialSceneActive ? .active : .inactive)
        self.widgetSnapshotStore = widgetSnapshotStore
            ?? (enableBonjour ? WidgetSnapshotStore() : WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()))
        self.onReloadWidgetTimelines = Self.resolveWidgetTimelineReloader(
            override: onReloadWidgetTimelines,
            enableBonjour: enableBonjour
        )
        surfaceLaunchCoordinator = OSSurfaceLaunchCoordinator(
            isHydrated: false,
            isSceneActive: initialSceneActive,
            isBlockedForPrivacy: resolvedLockController.shouldBlockVideoFrames,
            lockGeneration: resolvedLockController.lockGeneration
        )
        self.hostStore = hostStore
        self.identityStore = identityStore
        self.groupStore = groupStore
        self.cloudflareAuthStore = cloudflareAuthStore
        self.cloudflareWebSignIn = cloudflareWebSignIn
        self.entitlementAdapter = entitlementAdapter
        self.videoRenderer = videoRenderer
        self.faceIDLockController = resolvedLockController
        self.macUnlockAuthenticator = macUnlockAuthenticator
        self.enableBonjour = enableBonjour
        self.clock = clock
        self.transportFactory = transportFactory
        self.connectionCheckProber = connectionCheckProber
        self.dualWSSCheckProber = dualWSSCheckProber
        self.bonjourCheckProber = bonjourCheckProber
        self.dualWSSEndpointResolver = dualWSSEndpointResolver
        self.hostAddressResolver = hostAddressResolver
        self.tailnetDialEndpoint = tailnetDialEndpoint
            ?? Self.tailnetPacketPathDialer(node: clientTailnet, hostStore: hostStore)
        self.clientTailnet = clientTailnet
        self.tailnetSettings = tailnetSettings
        isRemoteAccessOn = tailnetSettings.isRemoteAccessOn
        clientDeviceName = Self.clientDeviceName(in: tailnetSettings)
        self.networkPathMonitor = networkPathMonitor
        self.failoverConfig = failoverConfig
        self.surfaceRequestTimeout = surfaceRequestTimeout
        let resolvedProductivity = productivityConfig
            ?? ClientProductivityConfiguration(audioDefaults: enableBonjour ? .standard : nil)
        self.audioController = audioController
        dictationBackend = resolvedProductivity.dictationBackend ?? SpeechAnalyzerDictationBackend()
        clientPasteboard = resolvedProductivity.pasteboard ?? SystemClientPasteboard()
        self.productivityConfig = resolvedProductivity
        fileDropSender = ClientFileDropSender(
            creditTimeout: resolvedProductivity.fileDropCreditTimeout,
            clock: resolvedProductivity.fileDropClock
        )
        productivity = ClientProductivityState(from: resolvedProductivity)
        touchAndToolbar = ClientTouchAndToolbarState.initial(from: resolvedProductivity)
        entitlementSnapshot = ClientEntitlementSnapshot.initial(for: entitlementAdapter.entitlementMode)
        installInitialObservers()
    }
}

extension WorkspaceStore {
    private func installInitialObservers() {
        videoRenderer.onRequestKeyframe = { [weak self] in
            guard let self else {
                return
            }
            Task { @MainActor in
                await self.sendControlMessage(.requestKeyframe)
            }
        }
        privacyCoverCoordinator.observeSceneDeactivation(
            onDeactivate: { [weak self] scene in
                _ = self?.applyScenePhaseChangeSynchronously(.inactive, targetWindows: scene?.windows)
            },
            onBackground: { [weak self] scene in
                _ = self?.applyScenePhaseChangeSynchronously(.background, targetWindows: scene?.windows)
            }
        )
    }

    func startDiscoveryAndLoad() async {
        await loadPairedHosts()
        await loadDeviceGroups()
        await refreshEntitlement()
        await reconcileWidgetSnapshotsOnStartup()
        markSurfaceLaunchHydratedAndDrainIfReady()
        if entitlementAdapter.entitlementMode.requiresSubscriptionCheck {
            await entitlementAdapter.startObservingUpdates { [weak self] updated in
                await MainActor.run {
                    guard let self else {
                        return
                    }
                    Task { @MainActor in
                        await self.applyEntitlementSnapshot(updated)
                    }
                }
            }
        }
        startNetworkPathMonitoring()
        guard enableBonjour, bonjourBrowser == nil else {
            return
        }
        let browser = BonjourDiscoveryBrowser()
        bonjourBrowser = browser
        browser.start { [weak self] hosts in
            Task { @MainActor in
                self?.discoveredHosts = hosts
            }
        }
    }

    func stopDiscovery() {
        bonjourBrowser?.stop()
        bonjourBrowser = nil
        stopNetworkPathMonitoring()
    }

    func setDiscoveredHostsForTesting(_ hosts: [DiscoveredLocalHost]) {
        discoveredHosts = hosts
    }

    func loadPairedHosts() async {
        do {
            pairedHosts = try await hostStore.loadHosts()
        } catch {
            lastErrorMessage = "Could not load paired Macs: \(String(describing: error))"
        }
    }

    func pairWithQRURI(_ uri: String) async throws(ClientPairingError) -> PairedHostRecord {
        let payload = try QRScannerAdapter.parseQRURI(uri, nowUnixSeconds: clock())
        try await ensurePairingAllowed(forHostPublicKeyHex: payload.hostPublicKey.hexString)
        pendingTailnetPairing = nil
        do {
            return try await performPairing(request: .qr(payload))
        } catch {
            pendingTailnetPairing = pendingTailnetPairing(after: error, uri: uri, payload: payload)
            throw error
        }
    }

    func pairWithManualInput(_ input: ManualPairingInput) async throws(ClientPairingError) -> PairedHostRecord {
        let parsed = try QRScannerAdapter.parseManualInput(input)
        try await ensurePairingAllowed(forHostPublicKeyHex: parsed.hostPublicKey.hexString)
        return try await performPairing(request: .manual(parsed))
    }

    func setClientDeviceName(_ name: String) {
        tailnetSettings.setDeviceName(name)
        clientDeviceName = Self.clientDeviceName(in: tailnetSettings)
    }

    static func clientDeviceName(in settings: ClientTailnetSettings) -> String {
        settings.deviceName ?? ClientTailnetSettings.deviceModelName()
    }

    func toggleOnScreenModifier(_ modifier: KeyModifiers) {
        keyboardForwarder.toggleOnScreenModifier(modifier)
    }

    func tapOnScreenKey(scancode: UInt16, extraModifiers: KeyModifiers = []) async {
        guard connectionState.isConnected,
              activeTransport != nil,
              isWorkspaceFocused,
              isEffectiveInputEnabled,
              readyInputSurfaceRevision != nil
        else {
            return
        }
        let events = keyboardForwarder.tapOnScreenKey(scancode: scancode, extraModifiers: extraModifiers)
        await dispatchInputEvents(events, allowKeyUpCleanup: true)
    }

    func triggerSystemAction(_ action: SystemAction) async {
        guard connectionState.isConnected,
              activeTransport != nil,
              isWorkspaceFocused,
              isEffectiveInputEnabled,
              readyInputSurfaceRevision != nil
        else {
            return
        }
        let events: [InputEvent] = [.systemAction(action)]
        keyboardForwarder.recordEmittedEvents(events)
        await dispatchInputEvents(events)
    }

    func handlePhysicalKeyDown(hidUsageCode: UInt16, modifiers: KeyModifiers) async {
        await enqueuePhysicalKeyDown(hidUsageCode: hidUsageCode, modifiers: modifiers)?.value
    }

    @discardableResult
    func enqueuePhysicalKeyDown(hidUsageCode: UInt16, modifiers: KeyModifiers) -> Task<Void, Never>? {
        guard isWorkspaceFocused,
              isEffectiveInputEnabled,
              activeTransport == nil || readyInputSurfaceRevision != nil
        else {
            return nil
        }
        let events = keyboardForwarder.handlePhysicalKeyDown(hidUsageCode: hidUsageCode, modifiers: modifiers)
        return enqueueInputEvents(events, physicalKeyDown: keyboardForwarder.lastPhysicalKeyDown)
    }

    func handlePhysicalKeyUp(hidUsageCode: UInt16, modifiers: KeyModifiers) async {
        await enqueuePhysicalKeyUp(hidUsageCode: hidUsageCode, modifiers: modifiers)?.value
    }

    @discardableResult
    func enqueuePhysicalKeyUp(hidUsageCode: UInt16, modifiers: KeyModifiers) -> Task<Void, Never>? {
        let events = keyboardForwarder.handlePhysicalKeyUp(hidUsageCode: hidUsageCode, modifiers: modifiers)
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    @discardableResult
    func enqueueReleaseHeldPhysicalKeysWithoutPausing() -> Task<Void, Never>? {
        let events = keyboardForwarder.releaseAllHeldKeysWithoutPausing()
        guard !events.isEmpty else {
            return nil
        }
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func setWorkspaceFocused(_ focused: Bool, reason: KeyboardPauseReason = .workspaceBlurred) async {
        await updateWorkspaceFocus(focused, reason: reason)?.value
    }

    @discardableResult
    func updateWorkspaceFocus(_ focused: Bool, reason: KeyboardPauseReason = .workspaceBlurred) -> Task<Void, Never>? {
        isResponderFocused = focused
        return enqueueReconcileWorkspaceFocus(pauseReason: reason)
    }

    func setModalPresented(_ presented: Bool) async {
        isModalPresented = presented
        await reconcileWorkspaceFocus(pauseReason: .modalPresented)
    }
}
