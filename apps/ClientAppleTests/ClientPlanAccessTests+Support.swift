import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
@testable import VetroClient

let yearlyPlanIDs: Set<String> = [StoreKitProductID.personalYearly.rawValue]

enum StartPath: String, CaseIterable, Sendable {
    case tapMac
    case tailscaleRoute
    case tunnelRoute
    case reconnect
    case widgetMac
    case widgetGroup
    case lock
    case sleep
    case wake

    var effects: [String] {
        switch self {
        case .tapMac: ["probe 192.168.1.20", "dial 192.168.1.20"]
        case .tailscaleRoute: ["dial 100.80.0.10"]
        case .tunnelRoute: ["dial studio.example.com"]
        case .reconnect: ["probe 192.168.1.21", "dial 192.168.1.21"]
        case .widgetMac, .widgetGroup: ["dial 192.168.1.21"]
        case .lock: ["lock"]
        case .sleep: ["sleep"]
        case .wake: ["wake", "dial 192.168.1.21"]
        }
    }
}

final class HeldAnswerStoreKitClient: StoreKitBillingClient, Sendable {
    private let base = CountingStoreKitClient()
    private let gate = Mutex<LifecycleGate?>(nil)

    var callCount: Int {
        base.callCount
    }

    func setVerifiedProductIDs(_ ids: Set<String>) {
        base.setVerifiedProductIDs(ids)
    }

    func setYearlyPlan(endsAt: Date) {
        base.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalYearly.rawValue, expirationDate: endsAt)
        ])
    }

    func holdAnswers() -> LifecycleGate {
        let next = LifecycleGate()
        gate.withLock { $0 = next }
        return next
    }

    func answerAtOnce() {
        gate.withLock { $0 = nil }
    }

    func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
        let answer = await base.currentVerifiedEntitlements()
        await gate.withLock { $0 }?.enterAndWait()
        return Task.isCancelled ? [] : answer
    }

    func loadProducts(ids: [String]) async throws -> [StoreKitProductInfo] {
        try await base.loadProducts(ids: ids)
    }

    func storefrontCountryCode() async -> String? {
        await base.storefrontCountryCode()
    }

    func purchase(productID: String) async throws -> StoreKitPurchaseResult {
        try await base.purchase(productID: productID)
    }

    func syncAppStore() async throws {
        try await base.syncAppStore()
    }

    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        base.observeTransactionUpdates(onReady: onReady, onVerifiedChange: onVerifiedChange)
    }
}

@MainActor
struct PlanHarness {
    let store: WorkspaceStore
    let billing: HeldAnswerStoreKitClient
    let effects: WakeEffectLog
    let studio: PairedHostRecord
    let book: PairedHostRecord
    let groupID: UUID

    static func make(
        mode: EntitlementMode = .storeKitManaged,
        productIDs: Set<String> = [],
        startsUp: Bool = true,
        transport: (any ClientTransportSession)? = nil
    ) async throws -> Self {
        let keychain = InMemoryClientKeychainBackend()
        let identityStore = ClientIdentityStore(backend: keychain)
        _ = try identityStore.loadOrCreateStaticKey()
        let groupStore = DeviceGroupStore(backend: keychain)
        let group = try await groupStore.createGroup(name: "Work", nowUnixSeconds: 100)
        guard let groupID = UUID(uuidString: group.id) else {
            throw ClientKeychainError.readFailed("The group ID is not a UUID.")
        }
        let studio = host("Studio Mac", endpoints: [
            "lan://192.168.1.20:54321", studioTailnetEndpoint, "cf://studio.example.com"
        ])
        let book = host("MacBook Pro", endpoints: ["lan://192.168.1.21:54321"], groupID: group.id)
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(studio)
        try await hostStore.saveHost(book)
        let billing = HeldAnswerStoreKitClient()
        billing.setVerifiedProductIDs(productIDs)
        let effects = WakeEffectLog()
        let welcome = try welcomeFrame()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: groupStore,
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: mode, billingClient: billing),
            faceIDLockController: FaceIDLockController(
                authPort: PowerAlwaysAvailableBiometricPort(),
                preferences: InMemoryClientPreferenceBackend(),
                initialSceneState: .active
            ),
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in
                transport ?? RecordingRouteTransport(incomingFrames: [welcome]) { effects.append("dial \($0)") }
            },
            connectionCheckProber: { host, _, _, _ in
                effects.append("probe \(host)")
                return 4
            },
            dualWSSCheckProber: { _, _, _, _ in 4 },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.0.10", port: 54321),
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 1),
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        let harness = Self(
            store: store,
            billing: billing,
            effects: effects,
            studio: studio,
            book: book,
            groupID: groupID
        )
        harness.recordActions()
        if startsUp {
            await store.startDiscoveryAndLoad()
        } else {
            await store.loadPairedHosts()
        }
        return harness
    }

    static func host(_ name: String, endpoints: [String], groupID: String? = nil) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            groupID: groupID,
            wakeMACAddresses: ["02:11:22:33:44:55"]
        )
    }

    static func code(_ name: String, endpoint: String) throws -> String {
        try PairingPayload(
            hostPublicKey: NoisePrivateKey().publicKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: [endpoint],
            hostName: name
        ).encodeURI()
    }

    func isRefused(at path: StartPath) async -> Bool {
        let bookID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: book.publicKeyHex)
        switch path {
        case .tapMac:
            return await isConnectRefused(over: nil)
        case .tailscaleRoute:
            return await isConnectRefused(over: studio.tailscaleRoute)
        case .tunnelRoute:
            return await isConnectRefused(over: studio.cloudflareNamedRoute)
        case .reconnect:
            store.beginAutomaticFailover(for: book)
            await store.failoverTask?.value
            return store.connectionState == .disconnected && store.failoverStatus == .idle
        case .widgetMac:
            return await store.handleIncomingSurfaceTarget(.host(bookID), source: .widgetURL) == .needsPlan
        case .widgetGroup:
            return await store.handleIncomingSurfaceTarget(.group(groupID), source: .widgetURL) == .needsPlan
        case .lock, .sleep:
            let action: HostPowerControlAction = path == .lock ? .lock : .sleep
            let request = OSSurfacePowerRequest(hostID: bookID, action: action, source: .appIntent)
            return await store.handleOSSurfacePowerRequest(request) == .failed(.needsPlan)
        case .wake:
            return await store.wakeHost(book) == .failed(.needsPlan)
        }
    }

    func tapBook() async {
        try? await store.connect(to: book)
    }

    func launchBook() async {
        let bookID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: book.publicKeyHex)
        _ = await store.handleIncomingSurfaceTarget(.host(bookID), source: .widgetURL)
    }

    private func isConnectRefused(over route: TransportRoute?) async -> Bool {
        do {
            try await store.connect(to: studio, preferredRoute: route)
            return false
        } catch {
            return error as? ClientPairingError == .needsPlan
        }
    }

    private func recordActions() {
        let effects = effects
        store.privacy.cover = .strong
        store.isProtectedDataAvailable = { true }
        store.wakeEntitlementStatusProvider = { .granted }
        store.wakeHasLocalNetworkOverride = { true }
        store.wakeOnLANClientOverride = WakeOnLANClient(
            broadcastTargets: { [WakeOnLANInterfaceTarget(interfaceIndex: 4, broadcastAddresses: ["192.168.1.255"])] },
            sendBroadcast: { _, _, _ in effects.append("wake") },
            hostAddressResolver: { _ in ["192.168.1.21"] },
            probeHost: { _, _, _, _ in },
            sleep: { _ in }
        )
        store.shortPowerQUICSenderOverride = { request, _, _ in
            effects.append("\(request.action)")
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
    }

    private static func welcomeFrame() throws -> WireFrame {
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
        let welcome = WelcomePayload(hostName: "Studio Mac", displays: [display], inputEnabled: true)
        return try WireFrame(channel: .control, payload: ControlMessage.welcome(welcome).encode())
    }
}
