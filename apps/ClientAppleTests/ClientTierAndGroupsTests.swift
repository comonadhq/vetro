import CoreProtocol
import CryptoNoise
import Foundation
import StoreKit
import StoreKitTest
import Synchronization
import Testing
@testable import VetroClient

private final class StoreKitTestBundleLocator {}

@MainActor
@Suite("StoreKit 2 Tiers, Self-Build Seam, and Device Groups", .serialized, .timeLimit(.minutes(1)))
struct ClientTierAndGroupsTests {
    @Test(
        "StoreKit 2 verifies purchase, offline, downgrade, pending, restore [control:client-storekit-tiers]"
    )
    func storeKitTestSessionCoversAllTierLifecycleScenarios() async throws {
        let session = try makeCleanStoreKitSession()
        let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged)
        await adapter.startObservingUpdates { _ in }
        defer {
            Task { await adapter.stopObservingUpdates() }
            session.clearTransactions()
            session.resetToDefaultState()
        }

        let initial = await adapter.checkTier()
        #expect(initial.tier == .free)
        #expect(initial.hasUnlimitedHosts == false)
        #expect(initial.canManageDeviceGroups == false)
        #expect(initial.canUseManagedRelay == false)

        #expect(await adapter.purchase(productID: .personalYearly) == .unlocked(.personalYearly))
        try await waitUntilMainActor { await adapter.checkTier().tier == .personalYearly }
        let afterYearly = await adapter.checkTier()
        #expect(afterYearly.tier == .personalYearly)
        #expect(afterYearly.hasUnlimitedHosts)
        #expect(afterYearly.canManageDeviceGroups)
        #expect(afterYearly.hostAllowance(forHostPublicKeyHex: "extra", in: []) == .personal)
        #expect(afterYearly.canUseManagedRelay == false)

        let offlineError = StoreKitError.networkError(URLError(.notConnectedToInternet))
        try await session.setSimulatedError(.generic(offlineError), forAPI: .loadProducts)
        try await session.setSimulatedError(.generic(offlineError), forAPI: .appStoreSync)
        try await verifyOfflineLANControlWithLiveStoreKit()
        try await session.setSimulatedError(nil, forAPI: .loadProducts)
        try await session.setSimulatedError(nil, forAPI: .appStoreSync)

        session.clearTransactions()
        try await waitUntilMainActor { await adapter.checkTier().tier == .free }
        #expect(await adapter.checkTier().tier == .free)

        session.askToBuyEnabled = true
        #expect(await adapter.purchase(productID: .personalLifetime) == .pending)
        let whilePending = await adapter.checkTier()
        #expect(whilePending.tier == .free)
        #expect(whilePending.hasPendingPurchase)

        let pendingCandidate = session.allTransactions().first { $0.pendingAskToBuyConfirmation }
        let pendingTx = try #require(pendingCandidate)
        try session.approveAskToBuyTransaction(identifier: pendingTx.identifier)
        let restored = await adapter.restorePurchases()
        #expect(restored.tier == .personalLifetime)
        #expect(restored.hasPendingPurchase == false)
        #expect(restored.canUseManagedRelay == false)
        await adapter.stopObservingUpdates()
    }

    @Test("Free user gets full control on 1 LAN host, upgrade prompt on 2nd host, and read-only on lapse")
    func freeTierLimitAndNonDestructiveReadOnlyDowngrade() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let billingClient = CountingStoreKitClient()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient
        )
        let transport1 = GatedOrderTransport(pauseFirstInput: false)
        let transport2 = GatedOrderTransport(pauseFirstInput: false)
        let store = makeClockedTierStore(
            keychain: keychain,
            adapter: adapter,
            transports: [transport1, transport2]
        )
        await store.refreshEntitlement()
        #expect(store.entitlementSnapshot.tier == .free)

        let host1URI = try makePairingURI(hostKey: NoisePrivateKey().publicKey, name: "Studio Mac")
        let host2URI = try makePairingURI(hostKey: NoisePrivateKey().publicKey, name: "MacBook Pro")

        let first = try await store.pairWithQRURI(host1URI)
        #expect(store.pairedHosts.count == 1)
        #expect(store.accessLevel(for: first) == .fullControl)

        await #expect(throws: ClientPairingError.tierLimitReached) {
            _ = try await store.pairWithQRURI(host2URI)
        }
        #expect(store.upgradePromptReason == .additionalHost(includedHostName: "Studio Mac"))
        #expect(store.pairedHosts == [first])

        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        await store.refreshEntitlement()
        #expect(store.entitlementSnapshot.tier == .personalYearly)

        let second = try await store.pairWithQRURI(host2URI)
        #expect(store.pairedHosts.count == 2)
        #expect(store.accessLevel(for: second) == .fullControl)

        billingClient.setVerifiedProductIDs([])
        await store.refreshEntitlement()
        #expect(store.entitlementSnapshot.tier == .free)
        #expect(store.pairedHosts.count == 2)
        #expect(store.accessLevel(for: first) == .fullControl)
        #expect(store.accessLevel(for: second) == .readOnlyDueToTierLimit)

        try await store.connect(to: second)
        try await waitUntilMainActor { store.connectionState.isConnected }
        #expect(store.activeHostAccessLevel == .readOnlyDueToTierLimit)
        #expect(store.isEffectiveInputEnabled == false)
        await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await store.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])
        #expect(await transport1.sentInputEvents.isEmpty)
        #expect(await transport2.sentInputEvents.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("Mid-session tier downgrade drops queued ordinary input while releasing already-sent keys")
    func midSessionDowngradeDropsQueuedOrdinaryInputAndReleasesInFlightKey() async throws {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let gatedTransport = GatedOrderTransport(pauseFirstInput: true)
        let (store, secondHost) = try await makeConnectedTwoHostPersonalStore(
            billingClient: billingClient,
            transport: gatedTransport
        )

        let firstKeyTask = store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await gatedTransport.waitUntilFirstInputPaused()
        let queuedKeyTask = store.enqueuePhysicalKeyDown(hidUsageCode: 0x05, modifiers: [])

        billingClient.setVerifiedProductIDs([])
        let downgradeTask = Task { @MainActor in
            await store.refreshEntitlement()
        }
        try await waitUntilMainActor { store.activeHostAccessLevel == .readOnlyDueToTierLimit }

        await gatedTransport.resumeFirstInput()
        await firstKeyTask?.value
        await queuedKeyTask?.value
        await downgradeTask.value

        #expect(
            await gatedTransport.sentInputEvents == [
                .key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: []),
                .key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [])
            ]
        )
        #expect(store.pairedHosts.contains { $0.publicKeyHex == secondHost.publicKeyHex })
        await store.disconnect(reason: "test complete")
    }

    @Test("Returning to foreground and mid-session expiry downgrade an active extra Mac to read-only")
    func foregroundReturnAndMidSessionExpiryDowngradeExtraMac() async throws {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let transport = GatedOrderTransport(pauseFirstInput: false)
        let (store, _) = try await makeConnectedTwoHostPersonalStore(
            billingClient: billingClient,
            transport: transport
        )

        await store.handleScenePhaseChange(.background)
        billingClient.setVerifiedProductIDs([])
        await store.handleScenePhaseChange(.active)
        try await waitUntilMainActor { store.readyInputSurfaceRevision != nil }

        #expect(store.entitlementSnapshot.tier == .free)
        #expect(store.activeHostAccessLevel == .readOnlyDueToTierLimit)
        #expect(store.isEffectiveInputEnabled == false)
        #expect(store.pairedHosts.count == 2)

        await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await store.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])
        #expect(await transport.sentInputEvents.isEmpty)

        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(
                productID: StoreKitProductID.personalYearly.rawValue,
                expirationDate: Date().addingTimeInterval(0.06)
            )
        ])
        await store.refreshEntitlement()
        #expect(store.entitlementSnapshot.tier == .personalYearly)
        #expect(store.activeHostAccessLevel == .fullControl)

        await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        try await waitUntilMainActor {
            store.activeHostAccessLevel == .readOnlyDueToTierLimit && store.sendQueueTail == nil
        }
        #expect(store.entitlementSnapshot.tier == .free)
        #expect(store.isEffectiveInputEnabled == false)
        #expect(store.pairedHosts.count == 2)

        await store.handlePhysicalKeyDown(hidUsageCode: 0x05, modifiers: [])
        await store.handlePhysicalKeyUp(hidUsageCode: 0x05, modifiers: [])
        #expect(
            await transport.sentInputEvents == [
                .key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: []),
                .key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [])
            ]
        )
        await store.disconnect(reason: "test complete")
    }

    @Test("Device Groups persist across restarts and obey Personal and self-built tier gating")
    func deviceGroupsPersistAndRespectTierGating() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let billingClient = CountingStoreKitClient()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient
        )
        let hostStore = PairedHostStore(backend: keychain)
        let store = makePolicyStore(keychain: keychain, hostStore: hostStore, adapter: adapter)
        await store.refreshEntitlement()

        #expect(await store.createDeviceGroup(named: "Home") == nil)
        #expect(store.upgradePromptReason == .deviceGroups)
        #expect(store.deviceGroups.isEmpty)

        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        await store.refreshEntitlement()

        let home = try #require(await store.createDeviceGroup(named: "Home"))
        let work = try #require(await store.createDeviceGroup(named: "Work"))
        let servers = try #require(await store.createDeviceGroup(named: "Servers"))
        #expect(store.deviceGroups.map(\.name) == ["Home", "Servers", "Work"])

        let hostA = makePairedHost(name: "Mac Studio", endpoint: "lan://192.168.1.10:54321", pairedAt: 100)
        let hostB = makePairedHost(name: "Mac mini", endpoint: "lan://192.168.1.11:54321", pairedAt: 200)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        await store.loadPairedHosts()
        await store.assignHost(hostA, toGroupID: home.id)
        await store.assignHost(hostB, toGroupID: servers.id)

        let restarted = makePolicyStore(
            keychain: keychain,
            hostStore: PairedHostStore(backend: keychain),
            adapter: adapter
        )
        await restarted.loadPairedHosts()
        await restarted.loadDeviceGroups()
        await restarted.refreshEntitlement()
        #expect(restarted.deviceGroups.map(\.id) == [home.id, servers.id, work.id])
        #expect(restarted.hosts(inGroupID: home.id).map(\.publicKeyHex) == [hostA.publicKeyHex])
        #expect(restarted.hosts(inGroupID: servers.id).map(\.publicKeyHex) == [hostB.publicKeyHex])

        await restarted.deleteDeviceGroup(home)
        #expect(restarted.pairedHosts.count == 2)
        #expect(restarted.hosts(inGroupID: home.id).isEmpty)
    }

    @Test("Assigning a Mac to a Device Group while connecting preserves group membership and connection time")
    func assigningGroupWhileConnectingPreservesGroupAndLastConnected() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let gatedTransport = GatedPairingTransport(pairError: nil, pauseConnect: true, pauseWelcome: false)
        let hostStore = PairedHostStore(backend: keychain)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: billingClient
            ),
            enableBonjour: false,
            clock: { 5000 },
            transportFactory: { _ in gatedTransport }
        )
        await store.refreshEntitlement()
        let workGroup = try #require(await store.createDeviceGroup(named: "Work"))
        let record = makePairedHost(name: "Studio Mac", endpoint: "lan://127.0.0.1:54321", pairedAt: 100)
        try await hostStore.saveHost(record)
        await store.loadPairedHosts()

        let connectTask = Task { @MainActor in
            try? await store.connect(to: record)
        }
        await gatedTransport.waitUntilPairingPaused()

        await store.assignHost(record, toGroupID: workGroup.id)
        await gatedTransport.resumePairing()
        await connectTask.value

        let saved = try #require(try await hostStore.loadHosts().first { $0.publicKeyHex == record.publicKeyHex })
        #expect(saved.groupID == workGroup.id)
        #expect(saved.lastConnectedAtUnixSeconds == 5000)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "VETRO_DISABLE_BILLING unlocks features with zero StoreKit calls [control:client-self-build-billing]"
    )
    func selfBuiltModeUnlocksWithoutStoreKitCallsAndOmitsLinksInAppStoreUI() async {
        let countingClient = CountingStoreKitClient()
        let selfBuiltAdapter = StoreKitEntitlementAdapter(
            entitlementMode: .selfBuilt,
            billingClient: countingClient
        )

        let snapshot = await selfBuiltAdapter.checkTier()
        #expect(snapshot.mode == .selfBuilt)
        #expect(snapshot.tier == .selfBuilt)
        #expect(snapshot.hasUnlimitedHosts)
        #expect(snapshot.canManageDeviceGroups)
        #expect(snapshot.hostAllowance(forHostPublicKeyHex: "extra", in: []) == .selfBuilt)
        #expect(snapshot.canUseManagedRelay == false)
        _ = await selfBuiltAdapter.purchase(productID: .personalYearly)
        _ = await selfBuiltAdapter.restorePurchases()
        #expect(countingClient.callCount == 0)
        #expect(await selfBuiltAdapter.storeKitCallCount == 0)

        #if VETRO_DISABLE_BILLING
            let defaultAdapter = StoreKitEntitlementAdapter(billingClient: countingClient)
            let buildSnapshot = await defaultAdapter.checkTier()
            #expect(buildSnapshot.tier == .selfBuilt)
            #expect(countingClient.callCount == 0)
        #endif

        for copy in PersonalUpgradeCopy.appStoreVisibleStrings {
            let lower = copy.lowercased()
            #expect(!lower.contains("self-build"))
            #expect(!lower.contains("self-built"))
            #expect(!lower.contains("vetro_disable_billing"))
            #expect(!lower.contains("github"))
        }
    }
}

extension ClientTierAndGroupsTests {
    func verifyOfflineLANControlWithLiveStoreKit() async throws {
        let liveClient = LiveStoreKitBillingClient()
        await #expect(throws: (any Error).self) {
            _ = try await liveClient.loadProducts(ids: [StoreKitProductID.personalYearly.rawValue])
        }
        await #expect(throws: (any Error).self) {
            try await liveClient.syncAppStore()
        }

        let fixture = try await LoopbackLANHostFixture.start(hostName: "Offline LAN Mac")
        let server = fixture.server
        defer { Task { await server.stop() } }
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: liveClient)
        let offlineStore = makePolicyStore(keychain: keychain, hostStore: hostStore, adapter: adapter)
        let firstHost = makePairedHost(name: "Studio Mac", endpoint: "lan://127.0.0.1:54321", pairedAt: 100)
        try await hostStore.saveHost(firstHost)
        await offlineStore.loadPairedHosts()
        await offlineStore.refreshEntitlement()
        #expect(offlineStore.entitlementSnapshot.tier == .personalYearly)

        let secondHost = try await offlineStore.pairWithQRURI(fixture.pairingURI)
        try await offlineStore.connect(to: secondHost)
        try await waitUntilMainActor { offlineStore.readyInputSurfaceRevision != nil }
        #expect(offlineStore.activeHostAccessLevel == .fullControl)

        await offlineStore.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await offlineStore.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])
        let expected: [InputEvent] = [
            .key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: []),
            .key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [])
        ]
        try await waitUntilMainActor { fixture.inputEvents() == expected }
        #expect(fixture.inputEvents() == expected)
        await offlineStore.disconnect(reason: "offline test complete")
    }

    func makeConnectedTwoHostPersonalStore(
        billingClient: any StoreKitBillingClient,
        transport: GatedOrderTransport
    ) async throws -> (WorkspaceStore, PairedHostRecord) {
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient
        )
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let firstHost = makePairedHost(name: "Studio Mac", endpoint: "lan://127.0.0.1:54321", pairedAt: 100)
        let secondHost = makePairedHost(name: "MacBook Pro", endpoint: "lan://127.0.0.1:54322", pairedAt: 200)
        try await store.hostStore.saveHost(firstHost)
        try await store.hostStore.saveHost(secondHost)
        await store.loadPairedHosts()
        await store.refreshEntitlement()
        try await store.connect(to: secondHost)
        try await waitUntilMainActor { store.readyInputSurfaceRevision != nil }
        #expect(store.activeHostAccessLevel == .fullControl)
        return (store, secondHost)
    }

    func makeCleanStoreKitSession() throws -> SKTestSession {
        let bundle = Bundle(for: StoreKitTestBundleLocator.self)
        let storeKitURL = try #require(bundle.url(forResource: "Vetro", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: storeKitURL)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.askToBuyEnabled = false
        return session
    }

    func makeClockedTierStore(
        keychain: InMemoryClientKeychainBackend,
        adapter: StoreKitEntitlementAdapter,
        transports: [GatedOrderTransport]
    ) -> WorkspaceStore {
        let transportIndex = Mutex<Int>(0)
        let nowSeconds = Mutex<Int64>(1000)
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: {
                nowSeconds.withLock { current -> Int64 in
                    current += 10
                    return current
                }
            },
            transportFactory: { _ in
                let idx = transportIndex.withLock { current -> Int in
                    current += 1
                    return current
                }
                return idx == 1 ? transports[0] : transports[1]
            }
        )
    }

    func makePolicyStore(
        keychain: InMemoryClientKeychainBackend,
        hostStore: PairedHostStore,
        adapter: StoreKitEntitlementAdapter
    ) -> WorkspaceStore {
        WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false
        )
    }

    func makePairedHost(name: String, endpoint: String, pairedAt: Int64) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: [endpoint],
            pairedAtUnixSeconds: pairedAt,
            lastConnectedAtUnixSeconds: nil
        )
    }

    func makePairingURI(hostKey: NoisePublicKey, name: String) throws -> String {
        try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: Int64(Date().timeIntervalSince1970) + 300,
            endpoints: ["lan://127.0.0.1:54321"],
            hostName: name
        ).encodeURI()
    }

    func waitUntilMainActor(
        timeout: Duration = .seconds(5),
        condition: @MainActor () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for tier condition")
                throw ProtocolError.invalidState(expected: "condition true", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
