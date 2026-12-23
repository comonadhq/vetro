import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
@testable import VetroClient

struct ControlledBiometricAuthPort: BiometricAuthPort {
    let onAuthenticate: @Sendable () async -> BiometricAuthOutcome

    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        await onAuthenticate()
    }
}

actor DelayedStartTailnetDriver: TailnetNodeDriver {
    private var queuedStatuses: [TailnetNodeStatus]
    private let steadyStatus: TailnetNodeStatus
    private(set) var openNodeSockets = 0

    init(statuses: [TailnetNodeStatus], steadyStatus: TailnetNodeStatus) {
        queuedStatuses = statuses
        self.steadyStatus = steadyStatus
    }

    func start(_: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        openNodeSockets = max(openNodeSockets, 1)
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        if !queuedStatuses.isEmpty {
            return queuedStatuses.removeFirst()
        }
        return steadyStatus
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {}
    func whois(remoteAddress _: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        throw .tailscalePeerDenied("Client serves no whois")
    }

    func ping(_: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        .reply(latency: .milliseconds(5))
    }

    func logout() async throws(TailnetDriverError) {}

    func stop() async {
        openNodeSockets = 0
    }

    func startRelay(tailnetPort _: UInt16, loopbackPort _: UInt16) async throws(TailnetDriverError) {
        throw .relayFailed("Client runs no relay")
    }

    nonisolated func tailnetSource(ofLoopbackPort _: UInt16) -> TailnetEndpoint? {
        nil
    }

    func closeFlow(loopbackPort _: UInt16, peer _: TailnetEndpoint) async {}

    func openPacketPath(to _: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        openNodeSockets += 1
        return 50001
    }

    func closePacketPath(port _: UInt16) async {
        if openNodeSockets > 1 {
            openNodeSockets -= 1
        }
    }

    func closeRelays() async {}
}

actor BlockedFirstStatusTailnetDriver: TailnetNodeDriver {
    private let readyStatus: TailnetNodeStatus
    private let firstStatusGate = LifecycleGate()
    private var openNodeSockets = 0
    private var statusCalls = 0
    private var firstStatusWaitTask: Task<Void, Never>?
    private(set) var completedFirstStatus = false
    var isStopped: Bool { openNodeSockets == 0 }

    init(readyStatus: TailnetNodeStatus) {
        self.readyStatus = readyStatus
    }

    func waitUntilBlocked() async {
        await firstStatusGate.waitUntilEntered()
        Task {
            try? await Task.sleep(for: .seconds(2))
            await firstStatusGate.release()
        }
    }

    func release() async {
        await firstStatusGate.release()
    }

    func start(_: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        openNodeSockets = max(openNodeSockets, 1)
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        guard openNodeSockets > 0 else {
            throw .notStarted
        }
        statusCalls += 1
        if statusCalls == 1 {
            let gate = firstStatusGate
            let waitTask = Task<Void, Never> { await gate.enterAndWait() }
            firstStatusWaitTask = waitTask
            await waitTask.value
            firstStatusWaitTask = nil
            completedFirstStatus = true
        }
        return readyStatus
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {}
    func whois(remoteAddress _: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        throw .tailscalePeerDenied("Client serves no whois")
    }

    func ping(_: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        .reply(latency: .milliseconds(5))
    }

    func logout() async throws(TailnetDriverError) {}
    func stop() async {
        await firstStatusWaitTask?.value
        openNodeSockets = 0
    }

    func startRelay(tailnetPort _: UInt16, loopbackPort _: UInt16) async throws(TailnetDriverError) {
        throw .relayFailed("Client runs no relay")
    }

    nonisolated func tailnetSource(ofLoopbackPort _: UInt16) -> TailnetEndpoint? { nil }
    func closeFlow(loopbackPort _: UInt16, peer _: TailnetEndpoint) async {}
    func openPacketPath(to _: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        guard openNodeSockets > 0 else { throw .notStarted }
        openNodeSockets += 1
        return 50001
    }

    func closePacketPath(port _: UInt16) async {
        if openNodeSockets > 1 { openNodeSockets -= 1 }
    }

    func closeRelays() async {}
}

final class GatedWidgetSnapshotBackend: WidgetSnapshotBackend, Sendable {
    private let storage = InMemoryWidgetSnapshotBackend()
    private let pauseHook = Mutex<(@Sendable () -> Void, @Sendable () async -> Void)?>(nil)

    func armPauseBeforeNextWrite(
        onPaused: @escaping @Sendable () -> Void,
        waitUntilResumed: @escaping @Sendable () async -> Void
    ) {
        pauseHook.withLock { $0 = (onPaused, waitUntilResumed) }
    }

    func readData(forKey key: String) throws(WidgetSnapshotError) -> Data? {
        try storage.readData(forKey: key)
    }

    func writeData(_ data: Data, forKey key: String) throws(WidgetSnapshotError) {
        if let hook = pauseHook.withLock({ current in
            defer { current = nil }
            return current
        }) {
            let semaphore = DispatchSemaphore(value: 0)
            hook.0()
            Task.detached {
                await hook.1()
                semaphore.signal()
            }
            semaphore.wait()
        }
        try storage.writeData(data, forKey: key)
    }

    func removeData(forKey key: String) throws(WidgetSnapshotError) {
        try storage.removeData(forKey: key)
    }
}

struct FallbackSnapshotRaceFixture {
    let store: WorkspaceStore
    let snapshotStore: WidgetSnapshotStore
    let gatedBackend: GatedWidgetSnapshotBackend
    let fallbackCoordinator: OSSurfacePowerCoordinator
    let hostA: PairedHostRecord
    let hostAID: UUID
    let hostBID: UUID
}

extension VetroPowerIntentsTests {
    func makeColdLockedPowerFixture(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        authPort: any BiometricAuthPort
    ) async throws -> PowerIntentFixture {
        OSSurfacePowerDispatch.clearBufferedRequest()
        OSSurfaceLaunchDispatch.clearBufferedLaunch()
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Studio Host",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.25:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let snapshotStore = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        let prefs = InMemoryClientPreferenceBackend()
        prefs.set(true, forKey: FaceIDLockController.preferenceKey)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: authPort,
                preferences: prefs,
                initialSceneState: .inactive
            ),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: snapshotStore,
            onReloadWidgetTimelines: {},
            initialSceneActive: false
        )
        store.registerForOSSurfaceLaunches()
        await store.loadPairedHosts()
        return PowerIntentFixture(
            store: store,
            snapshotStore: snapshotStore,
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostKey.publicKey.hexString)
        )
    }

    func makeColdBackgroundTailnetStore(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        driver: RecordingTailnetNodeDriver,
        entitlementMode: EntitlementMode
    ) async throws -> (WorkspaceStore, UUID) {
        try await makeColdBackgroundTailnetStore(
            hostKey: hostKey,
            clientKey: clientKey,
            tailnet: makeTestClientTailnet(driver: driver),
            entitlementMode: entitlementMode
        )
    }

    func makeColdBackgroundTailnetStore(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        tailnet: ClientTailnet,
        entitlementMode: EntitlementMode,
        surfaceRequestTimeout: Duration = .seconds(5)
    ) async throws -> (WorkspaceStore, UUID) {
        let hostNodeID = try TailnetStableNodeID(validating: "nStudio1CNTRL")
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let hostRecord = PairedHostRecord(
            hostName: "Tailscale Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil,
            stableNodeID: hostNodeID.rawValue
        )
        try await hostStore.saveHost(hostRecord)
        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: entitlementMode,
                billingClient: billing
            ),
            faceIDLockController: FaceIDLockController(
                preferences: InMemoryClientPreferenceBackend(),
                initialSceneState: .inactive
            ),
            enableBonjour: false,
            clientTailnet: tailnet,
            tailnetSettings: settings,
            networkPathMonitor: nil,
            surfaceRequestTimeout: surfaceRequestTimeout,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {},
            initialSceneActive: false
        )
        return (store, WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostRecord.publicKeyHex))
    }

    func makeColdLockedTailnetStore(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        tailnet: ClientTailnet,
        surfaceRequestTimeout: Duration = .seconds(5)
    ) async throws -> (WorkspaceStore, UUID) {
        let hostNodeID = try TailnetStableNodeID(validating: "nStudio1CNTRL")
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let hostRecord = PairedHostRecord(
            hostName: "Tailscale Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil,
            stableNodeID: hostNodeID.rawValue
        )
        try await hostStore.saveHost(hostRecord)
        let prefs = InMemoryClientPreferenceBackend()
        prefs.set(true, forKey: FaceIDLockController.preferenceKey)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: PowerAlwaysAvailableBiometricPort(),
                preferences: prefs,
                initialSceneState: .inactive
            ),
            enableBonjour: false,
            clientTailnet: tailnet,
            tailnetSettings: settings,
            networkPathMonitor: nil,
            surfaceRequestTimeout: surfaceRequestTimeout,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {},
            initialSceneActive: false
        )
        store.registerForOSSurfaceLaunches()
        await store.loadPairedHosts()
        return (store, WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostRecord.publicKeyHex))
    }

    func makeFallbackSnapshotRaceFixture() async throws -> FallbackSnapshotRaceFixture {
        let clientKey = NoisePrivateKey()
        let hostA = makeTestHostRecord(name: "Host A", ip: "192.168.1.10", pairedAt: 1_799_000_000)
        let hostB = makeTestHostRecord(name: "Host B", ip: "192.168.1.11", pairedAt: 1_799_000_100)
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)

        let gatedBackend = GatedWidgetSnapshotBackend()
        let snapshotStore = WidgetSnapshotStore(backend: gatedBackend)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: snapshotStore,
            onReloadWidgetTimelines: {}
        )
        await store.loadPairedHosts()
        await store.syncWidgetSnapshotsSerialized()

        let fallbackCoordinator = OSSurfacePowerCoordinator.makeLiveFallback(
            dependencies: FallbackPowerDependencies(
                authorizationState: {
                    PowerAuthorizationState(isAppLocked: false, lockGeneration: 0, isProtectedDataAvailable: true)
                },
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: keychain),
                authStore: CloudflareAuthStore(backend: keychain),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                snapshotStore: snapshotStore,
                reloadTimelines: {},
                shortPowerSender: { action, record, _, _, _, _ in
                    .completed(
                        result: PowerActionResult(requestID: UUID(), action: action, status: .done),
                        route: record.parsedRoutes[0]
                    )
                }
            )
        )
        return FallbackSnapshotRaceFixture(
            store: store,
            snapshotStore: snapshotStore,
            gatedBackend: gatedBackend,
            fallbackCoordinator: fallbackCoordinator,
            hostA: hostA,
            hostAID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex),
            hostBID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex)
        )
    }

    private func makeTestHostRecord(name: String, ip: String, pairedAt: Int64) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://\(ip):51000"],
            pairedAtUnixSeconds: pairedAt,
            lastConnectedAtUnixSeconds: nil
        )
    }

    func makeBlockedStatusTailnet(driver: BlockedFirstStatusTailnetDriver) -> ClientTailnet {
        ClientTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
                stateDirectory: FileManager.default.temporaryDirectory
                    .appendingPathComponent("tailnet-blocked-\(UUID().uuidString)"),
                stateKey: SymmetricKey(size: .bits256)
            )
        )
    }
}
