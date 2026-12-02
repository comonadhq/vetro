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
    case connected(hostName: String, displays: [DisplayDescriptor], hostInputEnabled: Bool)
    case failed(String)

    var isConnected: Bool {
        if case .connected = self {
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
}

enum StoreOperationState: Equatable, Sendable {
    case idle
    case pairing
    case connecting
}

@MainActor
@Observable
final class WorkspaceStore {
    private(set) var pairedHosts: [PairedHostRecord] = []
    private(set) var discoveredHosts: [DiscoveredLocalHost] = []
    var deviceGroups: [DeviceGroup] = []
    var selectedGroupID: String?
    var entitlementSnapshot = ClientEntitlementSnapshot.initial()
    var availableProducts: [StoreKitProductInfo] = []
    var upgradePromptReason: UpgradePromptReason?
    var activeHostAccessLevel: HostAccessLevel = .fullControl
    var activeConnectedHostPublicKeyHex: String?
    var activeTransportRoute: TransportRoute?
    var diagnosticHost: PairedHostRecord?
    var diagnosticResults: [RouteDiagnosticResult] = []
    var isRunningConnectionCheck = false
    var connectionState: ClientConnectionState = .disconnected
    var activeDisplayID: UInt32?
    var inputMode: WorkspaceInputSurfaceMode = .trackpad
    private(set) var isSceneActive = true
    private(set) var isModalPresented = false
    var isResponderFocused = true
    var lastErrorMessage: String?

    var isWorkspaceFocused: Bool {
        isSceneActive
            && !isModalPresented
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

    var cursorState = PredictedCursorState()
    var trackpadEngine = TrackpadGestureEngine()
    var physicalPointerTracker = PhysicalPointerButtonTracker()
    var keyboardForwarder = PhysicalKeyboardForwarder()
    let videoRenderer: HardwareVideoRenderer
    let faceIDLockController: FaceIDLockController
    let privacyCoverCoordinator = WindowPrivacyCoverCoordinator()

    var sessionStateMachine = SessionStateMachine()
    var activeTransport: (any ClientTransportSession)?
    var receiveLoopTask: Task<Void, Never>?
    @ObservationIgnored var sendQueueTail: Task<Void, Never>?
    @ObservationIgnored var sendQueueGeneration: UInt64 = 0
    @ObservationIgnored var dispatchedHeldScancodes: Set<UInt16> = []
    @ObservationIgnored var dispatchedHeldButtons: Set<MouseButton> = []
    @ObservationIgnored var entitlementExpiryTask: Task<Void, Never>?
    @ObservationIgnored var activeConnectToken: UUID?
    @ObservationIgnored var connectionCheckGeneration: UInt64 = 0
    @ObservationIgnored var connectionCheckTask: Task<Void, Never>?
    var activeSessionToken = UUID()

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
    let dualWSSEndpointResolver: DualWSSEndpointResolver
    let hostAddressResolver: ConnectionCheckEngine.HostAddressResolver
    let clientDeviceName: String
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
        faceIDLockController: FaceIDLockController = FaceIDLockController(),
        enableBonjour: Bool = true,
        clientDeviceName: String = "Vetro Client",
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) },
        transportFactory: @escaping QRScannerAdapter.TransportFactory = {
            LiveClientTransportSession(clientStaticKey: $0)
        },
        connectionCheckProber: ConnectionCheckEngine.QUICRouteProber? = nil,
        dualWSSCheckProber: ConnectionCheckEngine.DualWSSRouteProber? = nil,
        dualWSSEndpointResolver: @escaping DualWSSEndpointResolver = { route, auth throws(NetworkAdapterError) in
            try DualWebSocketEndpoint(route: route, auth: auth)
        },
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        }
    ) {
        self.hostStore = hostStore
        self.identityStore = identityStore
        self.groupStore = groupStore
        self.cloudflareAuthStore = cloudflareAuthStore
        self.cloudflareWebSignIn = cloudflareWebSignIn
        self.entitlementAdapter = entitlementAdapter
        self.videoRenderer = videoRenderer
        self.faceIDLockController = faceIDLockController
        self.enableBonjour = enableBonjour
        self.clientDeviceName = clientDeviceName
        self.clock = clock
        self.transportFactory = transportFactory
        self.connectionCheckProber = connectionCheckProber
        self.dualWSSCheckProber = dualWSSCheckProber
        self.dualWSSEndpointResolver = dualWSSEndpointResolver
        self.hostAddressResolver = hostAddressResolver
        entitlementSnapshot = ClientEntitlementSnapshot.initial(for: entitlementAdapter.entitlementMode)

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
    }

    func loadPairedHosts() async {
        do {
            pairedHosts = try await hostStore.loadHosts()
        } catch {
            lastErrorMessage = "\(error)"
        }
    }

    func pairWithQRURI(_ uri: String) async throws(ClientPairingError) -> PairedHostRecord {
        let payload = try QRScannerAdapter.parseQRURI(uri, nowUnixSeconds: clock())
        try await ensurePairingAllowed(forHostPublicKeyHex: payload.hostPublicKey.hexString)
        return try await performPairing(request: .qr(payload))
    }

    func pairWithManualInput(_ input: ManualPairingInput) async throws(ClientPairingError) -> PairedHostRecord {
        let parsed = try QRScannerAdapter.parseManualInput(input)
        try await ensurePairingAllowed(forHostPublicKeyHex: parsed.hostPublicKey.hexString)
        return try await performPairing(request: .manual(parsed))
    }

    func removeHost(_ record: PairedHostRecord) async {
        do {
            try await hostStore.removeHost(publicKeyHex: record.publicKeyHex)
        } catch {
            lastErrorMessage = "\(error)"
            return
        }
        pairedHosts.removeAll { $0.publicKeyHex == record.publicKeyHex }
        if activeConnectedHostPublicKeyHex == record.publicKeyHex {
            await disconnect(reason: "host removed")
        }
        await loadPairedHosts()
    }

    func toggleOnScreenModifier(_ modifier: KeyModifiers) {
        keyboardForwarder.toggleOnScreenModifier(modifier)
    }

    func tapOnScreenKey(scancode: UInt16, extraModifiers: KeyModifiers = []) async {
        guard isWorkspaceFocused, isEffectiveInputEnabled else {
            return
        }
        let events = keyboardForwarder.tapOnScreenKey(scancode: scancode, extraModifiers: extraModifiers)
        await dispatchInputEvents(events, allowKeyUpCleanup: true)
    }

    func triggerSystemAction(_ action: SystemAction) async {
        guard isWorkspaceFocused, isEffectiveInputEnabled else {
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
        guard isWorkspaceFocused, isEffectiveInputEnabled else {
            return nil
        }
        let events = keyboardForwarder.handlePhysicalKeyDown(hidUsageCode: hidUsageCode, modifiers: modifiers)
        return enqueueInputEvents(events)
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

extension WorkspaceStore {
    @discardableResult
    func applyScenePhaseChangeSynchronously(
        _ phase: ScenePhase,
        targetWindows: [UIWindow]? = nil
    ) -> Task<Void, Never>? {
        switch phase {
        case .active:
            isSceneActive = true
            faceIDLockController.handleSceneDidBecomeActive()
            let requiresSubscriptionCheck = entitlementAdapter.entitlementMode.requiresSubscriptionCheck
            if !faceIDLockController.shouldBlockVideoFrames {
                privacyCoverCoordinator.removeCovers()
                let focusTask: Task<Void, Never>?
                if connectionState.isConnected {
                    videoRenderer.handleSceneDidBecomeActive()
                    focusTask = enqueueReconcileWorkspaceFocus(pauseReason: .sceneInactive)
                } else {
                    focusTask = nil
                }
                guard requiresSubscriptionCheck else {
                    return focusTask
                }
                return Task { @MainActor [weak self] in
                    await focusTask?.value
                    await self?.refreshEntitlement()
                }
            }
            return Task { @MainActor [weak self] in
                await Task.yield()
                guard let self else {
                    return
                }
                if self.isSceneActive {
                    self.privacyCoverCoordinator.removeCovers()
                }
                if requiresSubscriptionCheck {
                    await self.refreshEntitlement()
                }
            }
        case .inactive:
            return applyDeactivationPrivacy(didEnterBackground: false, targetWindows: targetWindows)
        case .background:
            return applyDeactivationPrivacy(didEnterBackground: true, targetWindows: targetWindows)
        @unknown default:
            return applyDeactivationPrivacy(didEnterBackground: false, targetWindows: targetWindows)
        }
    }

    private func applyDeactivationPrivacy(
        didEnterBackground: Bool,
        targetWindows: [UIWindow]?
    ) -> Task<Void, Never>? {
        faceIDLockController.handleSceneWillDeactivateOrBackground(isBackground: didEnterBackground)
        if faceIDLockController.shouldBlockVideoFrames {
            videoRenderer.blankForPrivacy()
            privacyCoverCoordinator.installCoversSynchronously(in: targetWindows)
        }
        isSceneActive = false
        if didEnterBackground, connectionState.isConnected {
            videoRenderer.handleSceneDidEnterBackground()
        }
        return enqueueReconcileWorkspaceFocus(pauseReason: .sceneInactive)
    }

    func handleScenePhaseChange(_ phase: ScenePhase) async {
        await applyScenePhaseChangeSynchronously(phase)?.value
    }

    func applyTrackpadOutput(_ output: TrackpadGestureOutput) async {
        await enqueueTrackpadOutput(output)?.value
    }

    @discardableResult
    func enqueueTrackpadOutput(
        _ output: TrackpadGestureOutput,
        allowWhileUnfocused: Bool = false
    ) -> Task<Void, Never>? {
        guard !output.events.isEmpty, (isWorkspaceFocused && isEffectiveInputEnabled) || allowWhileUnfocused else {
            return nil
        }
        keyboardForwarder.recordEmittedEvents(output.events)
        return enqueueInputEvents(
            output.events,
            allowWhileViewOnly: allowWhileUnfocused,
            allowWhileUnfocused: allowWhileUnfocused
        )
    }

    func handleIndirectPointerBegan(location: CGPoint, in bounds: CGSize, buttons: Set<MouseButton>) async {
        await enqueueIndirectPointerBegan(location: location, in: bounds, buttons: buttons)?.value
    }

    @discardableResult
    func enqueueIndirectPointerBegan(
        location: CGPoint,
        in bounds: CGSize,
        buttons: Set<MouseButton>
    ) -> Task<Void, Never>? {
        guard isWorkspaceFocused, isEffectiveInputEnabled else {
            return nil
        }
        let events = physicalPointerTracker.handleIndirectPointerBegan(
            location: location,
            in: bounds,
            buttons: buttons,
            cursor: &cursorState
        )
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events)
    }

    @discardableResult
    func enqueueIndirectPointerMoved(
        location: CGPoint,
        in bounds: CGSize,
        activeButtons: Set<MouseButton>?
    ) -> Task<Void, Never>? {
        guard isWorkspaceFocused, isEffectiveInputEnabled else {
            return nil
        }
        let events = physicalPointerTracker.handleIndirectPointerMoved(
            location: location,
            in: bounds,
            activeButtons: activeButtons,
            cursor: &cursorState
        )
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events)
    }

    func handleIndirectPointerEnded(location: CGPoint, in bounds: CGSize, remainingButtons: Set<MouseButton>) async {
        await enqueueIndirectPointerEnded(location: location, in: bounds, remainingButtons: remainingButtons)?.value
    }

    @discardableResult
    func enqueueIndirectPointerEnded(
        location: CGPoint,
        in bounds: CGSize,
        remainingButtons: Set<MouseButton>
    ) -> Task<Void, Never>? {
        let events = physicalPointerTracker.handleIndirectPointerEnded(
            location: location,
            in: bounds,
            remainingButtons: remainingButtons,
            cursor: &cursorState
        )
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    @discardableResult
    func enqueueCancelIndirectPointerButtons() -> Task<Void, Never>? {
        let events = physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState)
        guard !events.isEmpty else {
            return nil
        }
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }
}
