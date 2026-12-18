import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore
@testable import VetroClient

struct PowerIntentFixture {
    let store: WorkspaceStore
    let snapshotStore: WidgetSnapshotStore
    let hostID: UUID

    @MainActor
    func tearDown() {
        store.unregisterForOSSurfaceLaunches()
        OSSurfacePowerDispatch.clearBufferedRequest()
        OSSurfaceLaunchDispatch.clearBufferedLaunch()
    }
}

struct FreeTierTwoHostFixture {
    let store: WorkspaceStore
    let extraHostID: UUID

    @MainActor
    func tearDown() {
        store.unregisterForOSSurfaceLaunches()
        OSSurfacePowerDispatch.clearBufferedRequest()
    }
}

struct TwoHostSerializationFixture {
    let store: WorkspaceStore
    let hostStore: PairedHostStore
    let snapshotStore: WidgetSnapshotStore
    let hostAID: UUID
    let hostBID: UUID
    let hostAPublicKeyHex: String
}

struct PowerAlwaysAvailableBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

final class LockedReadClientKeychainBackend: ClientKeychainBackend, Sendable {
    func readData(service _: String, account _: String) throws(ClientKeychainError) -> Data? {
        throw .readFailed("errSecInteractionNotAllowed")
    }

    func writeData(_: Data, service _: String, account _: String) throws(ClientKeychainError) {
        throw .writeFailed("errSecInteractionNotAllowed")
    }

    func deleteData(service _: String, account _: String) throws(ClientKeychainError) {
        throw .deleteFailed("errSecInteractionNotAllowed")
    }
}

extension VetroPowerIntentsTests {
    func makeAwakeSnapshotStore(hostID: UUID, hostName: String) throws -> WidgetSnapshotStore {
        let snapshotStore = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        try snapshotStore.syncWidgetSnapshots(
            hosts: [
                WidgetHostSnapshot(
                    id: hostID,
                    displayName: hostName,
                    groupID: nil,
                    groupName: nil,
                    powerState: .awake,
                    lastConnectedAtUnixSeconds: nil,
                    updatedAtUnixSeconds: 1_800_000_000,
                    powerStateUpdatedAtUnixSeconds: 1_800_000_000
                )
            ],
            groups: [],
            nowUnixSeconds: 1_800_000_000
        )
        return snapshotStore
    }

    func makeRefusingPowerCoordinator(
        record: PairedHostRecord,
        clientKey: NoisePrivateKey,
        snapshotStore: WidgetSnapshotStore
    ) -> OSSurfacePowerCoordinator {
        let refusingClient = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { request, _, _ throws(NetworkAdapterError) in
                PowerActionResult(requestID: request.requestID, action: request.action, status: .refusedViewOnly)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        return OSSurfacePowerCoordinator(
            authorizationState: {
                PowerAuthorizationState(isAppLocked: false, lockGeneration: 0, isProtectedDataAvailable: true)
            },
            isPairing: { false },
            loadHosts: { [record] },
            loadIdentityKey: { clientKey },
            isHostFullControl: { _, _ in true },
            sendPowerAction: { action, hostRecord, _, hostPublicKey, _, canSendPowerFrame in
                await refusingClient.sendPowerAction(
                    action,
                    routes: hostRecord.parsedRoutes,
                    hostPublicKey: hostPublicKey,
                    hostAllowance: .personal,
                    canSendPowerFrame: canSendPowerFrame
                )
            },
            updatePowerStateSnapshot: { updatedHostID, powerState, nowUnixSeconds in
                try? snapshotStore.updatePowerStateSnapshot(
                    hostID: updatedHostID,
                    powerState: powerState,
                    nowUnixSeconds: nowUnixSeconds
                )
            },
            clock: { 1_800_000_100 },
            onHostMissing: {}
        )
    }

    func makeStoreFixture(
        hostName: String,
        hostPublicKey: NoisePublicKey,
        clientStaticKey: NoisePrivateKey,
        endpoints: [String],
        enableFaceIDLock: Bool = false,
        authPort: any BiometricAuthPort = LocalAuthenticationBiometricPort(),
        clock: @escaping @Sendable () -> Int64 = { 1_800_000_000 },
        onReload: @escaping @Sendable () -> Void = {}
    ) async throws -> PowerIntentFixture {
        OSSurfacePowerDispatch.clearBufferedRequest()
        OSSurfaceLaunchDispatch.clearBufferedLaunch()
        let keychain = InMemoryClientKeychainBackend()
        let identityStore = ClientIdentityStore(backend: keychain)
        try keychain.writeData(
            clientStaticKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: hostName,
            publicKeyHex: hostPublicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let snapshotStore = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        let prefs = InMemoryClientPreferenceBackend()
        if enableFaceIDLock {
            prefs.set(true, forKey: FaceIDLockController.preferenceKey)
        }
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(authPort: authPort, preferences: prefs),
            enableBonjour: false,
            clock: clock,
            networkPathMonitor: nil,
            widgetSnapshotStore: snapshotStore,
            onReloadWidgetTimelines: onReload
        )
        store.registerForOSSurfaceLaunches()
        await store.loadPairedHosts()
        await store.syncWidgetSnapshotsSerialized()
        return PowerIntentFixture(
            store: store,
            snapshotStore: snapshotStore,
            hostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostPublicKey.hexString)
        )
    }

    func makeFreeTierTwoHostFixture(clientStaticKey: NoisePrivateKey) async throws -> FreeTierTwoHostFixture {
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientStaticKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let primary = PairedHostRecord(
            hostName: "Primary Host",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.10:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let extra = PairedHostRecord(
            hostName: "Extra Host",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.11:51000"],
            pairedAtUnixSeconds: 1_799_000_100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(primary)
        try await hostStore.saveHost(extra)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: CountingStoreKitClient()
            ),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {}
        )
        store.entitlementSnapshot = ClientEntitlementSnapshot(
            mode: .storeKitManaged,
            tier: .free,
            hasPendingPurchase: false
        )
        store.registerForOSSurfaceLaunches()
        await store.loadPairedHosts()
        return FreeTierTwoHostFixture(
            store: store,
            extraHostID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: extra.publicKeyHex)
        )
    }

    func makeBackgroundTailnetPowerStore(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        driver: RecordingTailnetNodeDriver
    ) async throws -> (WorkspaceStore, UUID) {
        let hostNodeID = try TailnetStableNodeID(validating: "nStudio1CNTRL")
        let tailnet = makeTestClientTailnet(driver: driver)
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
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clientTailnet: tailnet,
            tailnetSettings: settings,
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend()),
            onReloadWidgetTimelines: {}
        )
        return (store, WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostRecord.publicKeyHex))
    }

    func makeTwoHostSerializationFixture(
        clock: @escaping @Sendable () -> Int64
    ) async throws -> TwoHostSerializationFixture {
        let clientKey = NoisePrivateKey()
        let hostAKey = NoisePrivateKey()
        let hostBKey = NoisePrivateKey()
        let keychain = InMemoryClientKeychainBackend()
        try keychain.writeData(
            clientKey.rawRepresentation,
            service: ClientIdentityStore.defaultService,
            account: ClientIdentityStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: keychain)
        let hostA = PairedHostRecord(
            hostName: "Host A",
            publicKeyHex: hostAKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.10:51000"],
            pairedAtUnixSeconds: 1_799_000_000,
            lastConnectedAtUnixSeconds: nil
        )
        let hostB = PairedHostRecord(
            hostName: "Host B",
            publicKeyHex: hostBKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.11:51000"],
            pairedAtUnixSeconds: 1_799_000_100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)

        let snapshotStore = WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clock: clock,
            networkPathMonitor: nil,
            widgetSnapshotStore: snapshotStore,
            onReloadWidgetTimelines: {}
        )
        await store.loadPairedHosts()
        await store.syncWidgetSnapshotsSerialized()
        return TwoHostSerializationFixture(
            store: store,
            hostStore: hostStore,
            snapshotStore: snapshotStore,
            hostAID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostA.publicKeyHex),
            hostBID: WidgetHostSnapshot.stableHostID(forPublicKeyHex: hostB.publicKeyHex),
            hostAPublicKeyHex: hostA.publicKeyHex
        )
    }
}
