import CoreProtocol
import CryptoNoise
import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import VetroClient

@MainActor
@Suite("StoreKit 2 Tiers, Self-Build Seam, and Device Groups", .serialized, .timeLimit(.minutes(1)))
struct ClientTierAndGroupsTests {
    @Test(
        "StoreKit 2 verifies purchase, offline, downgrade, pending, restore [control:client-storekit-tiers]"
    )
    func storeKitTestSessionCoversAllTierLifecycleScenarios() async throws {
        try await withCleanStoreKitSession { session in
            let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged)
            let (updates, updatesContinuation) = AsyncStream.makeStream(of: ClientEntitlementSnapshot.self)
            await adapter.startObservingUpdates { snapshot in
                updatesContinuation.yield(snapshot)
            }
            var scenarioError: (any Error)?
            do {
                try await verifyStoreKitTierLifecycle(
                    session: session,
                    adapter: adapter,
                    updates: updates
                )
            } catch {
                scenarioError = error
            }
            await adapter.stopObservingUpdates()
            updatesContinuation.finish()
            if let scenarioError {
                throw scenarioError
            }
        }
    }

    @Test("The end of a plan releases a held key, ends the Session and keeps each Mac [control:client-plan-lapse]")
    func endOfThePlanReleasesTheHeldKeyAndKeepsEachMac() async throws {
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
        try await waitUntilMainActor { store.connectionState == .disconnected }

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
        #expect(store.isPlanPagePresented)
        #expect(await gatedTransport.closed)
        #expect(try await store.hostStore.loadHosts().map(\.hostName).sorted() == ["MacBook Pro", "Studio Mac"])
        await store.removeHost(secondHost)
        #expect(store.pairedHosts.map(\.hostName) == ["Studio Mac"])
    }

    @Test("Device Groups work with no plan and persist across restarts")
    func deviceGroupsWorkWithNoPlanAndPersist() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient()
        )
        let hostStore = PairedHostStore(backend: keychain)
        let store = makePolicyStore(keychain: keychain, hostStore: hostStore, adapter: adapter)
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
        #expect(store.planAccess == .needsPlan)
        #expect(!store.isPlanPagePresented)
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

        #expect(await selfBuiltAdapter.verifyEntitlement() == .initial(for: .selfBuilt))
        #expect(await selfBuiltAdapter.hasPlan())
        #expect(await selfBuiltAdapter.purchase(productID: .personalYearly) == .failed(.notForSale))
        #expect(await selfBuiltAdapter.restorePurchases(known: .none).outcome == .restored)
        #expect(await selfBuiltAdapter.latestSubscription() == nil)
        #expect(await !selfBuiltAdapter.openSubscriptionManagement())
        for await _ in await selfBuiltAdapter.subscriptionChanges() {}
        #expect(countingClient.callCount == 0)
        #expect(await selfBuiltAdapter.storeKitCallCount == 0)

        #if VETRO_DISABLE_BILLING
            let defaultAdapter = StoreKitEntitlementAdapter(billingClient: countingClient)
            #expect(await defaultAdapter.verifyEntitlement() == .initial(for: .selfBuilt))
            #expect(countingClient.callCount == 0)
        #endif
    }
}

extension ClientTierAndGroupsTests {
    private func verifyStoreKitTierLifecycle(
        session: SKTestSession,
        adapter: StoreKitEntitlementAdapter,
        updates: AsyncStream<ClientEntitlementSnapshot>
    ) async throws {
        let planBeforeThePurchase = await adapter.verifyEntitlement().plan
        #expect(planBeforeThePurchase == .none)

        #expect(await adapter.purchase(productID: .personalYearly) == .unlocked)
        try await waitUntilMainActor { await adapter.hasPlan() }
        guard case .yearly = await adapter.verifyEntitlement().plan else {
            Issue.record("Expected a yearly plan")
            return
        }

        let offlineError = StoreKitError.networkError(URLError(.notConnectedToInternet))
        try await session.setSimulatedError(.generic(offlineError), forAPI: .loadProducts)
        try await session.setSimulatedError(.generic(offlineError), forAPI: .appStoreSync)
        try await verifyOfflineLANControlWithLiveStoreKit()
        try await session.setSimulatedError(nil, forAPI: .loadProducts)
        try await session.setSimulatedError(nil, forAPI: .appStoreSync)

        let yearlyTx = try #require(
            session.allTransactions().first {
                $0.productIdentifier == StoreKitProductID.personalYearly.rawValue
            }
        )
        try session.refundTransaction(identifier: yearlyTx.identifier)
        var downgradedSnapshot: ClientEntitlementSnapshot?
        for await snapshot in updates where snapshot.plan == .none {
            downgradedSnapshot = snapshot
            break
        }
        _ = try #require(downgradedSnapshot)
        #expect(await adapter.verifyEntitlement().plan == .none)

        session.askToBuyEnabled = true
        #expect(await adapter.purchase(productID: .personalLifetime) == .pending)
        let whilePending = await adapter.verifyEntitlement()
        #expect(whilePending.plan == .none)
        #expect(whilePending.hasPendingPurchase)

        let pendingCandidate = session.allTransactions().first { $0.pendingAskToBuyConfirmation }
        let pendingTx = try #require(pendingCandidate)
        try session.approveAskToBuyTransaction(identifier: pendingTx.identifier)
        var approvedSnapshot: ClientEntitlementSnapshot?
        for await snapshot in updates {
            if snapshot.plan == .once, !snapshot.hasPendingPurchase {
                approvedSnapshot = snapshot
                break
            }
        }
        _ = try #require(approvedSnapshot)

        let restored = await adapter.restorePurchases(known: .none)
        #expect(restored.outcome == .restored)
        #expect(restored.snapshot.plan == .once)
        #expect(restored.snapshot.hasPendingPurchase == false)
    }

    func verifyOfflineLANControlWithLiveStoreKit() async throws {
        let liveClient = LiveStoreKitBillingClient()
        await #expect(throws: (any Error).self) {
            _ = try await liveClient.loadProducts(ids: [StoreKitProductID.personalYearly.rawValue])
        }
        await #expect(throws: (any Error).self) {
            try await liveClient.syncAppStore()
        }

        let fixture = try await LoopbackLANHostFixture.start(hostName: "Offline LAN Mac")
        var runError: (any Error)?
        do {
            let keychain = InMemoryClientKeychainBackend()
            let hostStore = PairedHostStore(backend: keychain)
            let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: liveClient)
            let offlineStore = makePolicyStore(keychain: keychain, hostStore: hostStore, adapter: adapter)
            let firstHost = makePairedHost(name: "Studio Mac", endpoint: "lan://127.0.0.1:54321", pairedAt: 100)
            try await hostStore.saveHost(firstHost)
            await offlineStore.loadPairedHosts()
            await offlineStore.refreshEntitlement()
            #expect(offlineStore.planAccess == .open)

            let secondHost = try await offlineStore.pairWithQRURI(fixture.pairingURI)
            try await offlineStore.connect(to: secondHost)
            try await waitUntilMainActor { offlineStore.readyInputSurfaceRevision != nil }
            #expect(offlineStore.isEffectiveInputEnabled)

            await offlineStore.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
            await offlineStore.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])
            let expected: [InputEvent] = [
                .key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: []),
                .key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [])
            ]
            try await waitUntilMainActor { fixture.inputEvents() == expected }
            #expect(fixture.inputEvents() == expected)
            await offlineStore.disconnect(reason: "offline test complete")
        } catch {
            runError = error
        }
        await fixture.server.stop()
        if let runError {
            throw runError
        }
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
        return (store, secondHost)
    }

    func waitUntilMainActor(
        condition: @MainActor () async -> Bool
    ) async throws {
        while await !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
