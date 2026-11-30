import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Observation
import SwiftUI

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

@MainActor
@Observable
final class WorkspaceStore {
    private(set) var pairedHosts: [PairedHostRecord] = []
    private(set) var discoveredHosts: [DiscoveredLocalHost] = []
    var connectionState: ClientConnectionState = .disconnected
    var activeDisplayID: UInt32?
    var inputMode: WorkspaceInputSurfaceMode = .trackpad
    var isWorkspaceFocused = true
    var lastErrorMessage: String?
    var activeShortAuthenticationString: String?

    var cursorState = PredictedCursorState()
    var trackpadEngine = TrackpadGestureEngine()
    var keyboardForwarder = PhysicalKeyboardForwarder()
    let videoRenderer: HardwareVideoRenderer

    var sessionStateMachine = SessionStateMachine()
    var activeTransport: (any ClientTransportSession)?
    var receiveLoopTask: Task<Void, Never>?
    var activeSessionToken = UUID()

    let hostStore: PairedHostStore
    let identityStore: ClientIdentityStore
    let pairingAdapter = QRScannerAdapter()
    let transportFactory: QRScannerAdapter.TransportFactory
    let clientDeviceName: String
    let clock: @Sendable () -> Int64
    private let enableBonjour: Bool
    private var bonjourBrowser: BonjourDiscoveryBrowser?

    init(
        hostStore: PairedHostStore = PairedHostStore(),
        identityStore: ClientIdentityStore = ClientIdentityStore(),
        videoRenderer: HardwareVideoRenderer = HardwareVideoRenderer(),
        enableBonjour: Bool = true,
        clientDeviceName: String = "Vetro Client",
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) },
        transportFactory: @escaping QRScannerAdapter.TransportFactory = { ClientQuicTransport(clientStaticKey: $0) }
    ) {
        self.hostStore = hostStore
        self.identityStore = identityStore
        self.videoRenderer = videoRenderer
        self.enableBonjour = enableBonjour
        self.clientDeviceName = clientDeviceName
        self.clock = clock
        self.transportFactory = transportFactory

        videoRenderer.onRequestKeyframe = { [weak self] in
            guard let self else {
                return
            }
            Task { @MainActor in
                await self.sendControlMessage(.requestKeyframe)
            }
        }
    }

    func startDiscoveryAndLoad() async {
        await loadPairedHosts()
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
        return try await performPairing(request: .qr(payload))
    }

    func pairWithManualInput(_ input: ManualPairingInput) async throws(ClientPairingError) -> PairedHostRecord {
        let parsed = try QRScannerAdapter.parseManualInput(input)
        return try await performPairing(request: .manual(parsed))
    }

    func removeHost(_ record: PairedHostRecord) async {
        do {
            try await hostStore.removeHost(publicKeyHex: record.publicKeyHex)
            pairedHosts = try await hostStore.loadHosts()
        } catch {
            lastErrorMessage = "\(error)"
        }
    }

    func setZoomScale(_ scale: CGFloat) {
        cursorState.setZoomScale(scale)
    }

    func toggleOnScreenModifier(_ modifier: KeyModifiers) {
        keyboardForwarder.toggleOnScreenModifier(modifier)
    }

    func tapOnScreenKey(scancode: UInt16) async {
        let events = keyboardForwarder.tapOnScreenKey(scancode: scancode)
        await dispatchInputEvents(events)
    }

    func triggerSystemAction(_ action: SystemAction) async {
        let events: [InputEvent] = [.systemAction(action)]
        keyboardForwarder.recordEmittedEvents(events)
        await dispatchInputEvents(events)
    }

    func handlePhysicalKeyDown(hidUsageCode: UInt16, modifiers: KeyModifiers) async {
        let events = keyboardForwarder.handlePhysicalKeyDown(hidUsageCode: hidUsageCode, modifiers: modifiers)
        await dispatchInputEvents(events)
    }

    func handlePhysicalKeyUp(hidUsageCode: UInt16, modifiers: KeyModifiers) async {
        let events = keyboardForwarder.handlePhysicalKeyUp(hidUsageCode: hidUsageCode, modifiers: modifiers)
        await dispatchInputEvents(events, allowWhileViewOnly: true)
    }

    func setWorkspaceFocused(_ focused: Bool, reason: KeyboardPauseReason = .workspaceBlurred) async {
        isWorkspaceFocused = focused
        if !focused {
            await releaseHeldInputsAndDrag(reason: reason)
        } else if connectionState.isConnected {
            keyboardForwarder.resumeForwarding()
        }
    }

    func handleScenePhaseChange(_ phase: ScenePhase) async {
        switch phase {
        case .active:
            guard connectionState.isConnected else {
                return
            }
            videoRenderer.handleSceneDidBecomeActive()
            if isWorkspaceFocused {
                keyboardForwarder.resumeForwarding()
            }
        case .inactive:
            await setWorkspaceFocused(false, reason: .sceneInactive)
        case .background:
            await setWorkspaceFocused(false, reason: .sceneInactive)
            if connectionState.isConnected {
                videoRenderer.handleSceneDidEnterBackground()
            }
        @unknown default:
            await setWorkspaceFocused(false, reason: .sceneInactive)
        }
    }

    func renderVideoPacket(_ packet: VideoFramePacket) {
        try? videoRenderer.renderStream(packet)
    }

    func applyTrackpadOutput(_ output: TrackpadGestureOutput) async {
        guard !output.events.isEmpty else {
            return
        }
        keyboardForwarder.recordEmittedEvents(output.events)
        await dispatchInputEvents(output.events)
    }

    private func performPairing(request: PairingRequest) async throws(ClientPairingError) -> PairedHostRecord {
        lastErrorMessage = nil
        connectionState = .pairing(provisionalSAS: nil)
        let context = PairingExecutionContext(
            hostStore: hostStore,
            identityStore: identityStore,
            clientName: clientDeviceName,
            nowUnixSeconds: clock(),
            transportFactory: transportFactory
        )
        do {
            let record = try await pairingAdapter.pairHost(
                request: request,
                context: context,
                onProvisionalSAS: { [weak self] sas in
                    Task { @MainActor in
                        self?.connectionState = .pairing(provisionalSAS: sas)
                    }
                }
            )
            await loadPairedHosts()
            connectionState = .disconnected
            return record
        } catch {
            connectionState = .failed(error.userMessage)
            lastErrorMessage = error.userMessage
            throw error
        }
    }
}
