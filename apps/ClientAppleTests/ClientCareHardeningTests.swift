import CoreProtocol
import CryptoNoise
import Foundation
import Testing
@testable import VetroClient

extension ClientCareTests {
    @Test("Stale uninstall confirm refusal with uninstallConfirm action clears confirming spinner")
    func staleUninstallRefusalClearsConfirmingState() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        _ = try #require(await store.openRemoveAppSheet())
        let sketch = try InstalledAppDescriptor(
            name: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            sizeBytes: 120_000_000,
            denialReason: nil
        )
        let previewReq = try #require(await store.requestUninstallPreview(for: sketch))
        let previewID = UUID()
        let preview = try ClientCareTestSupport.makeSketchUninstallPreview(
            requestID: previewReq,
            previewID: previewID
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.uninstall(preview)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.uninstallPreview?.previewID == previewID
        }

        let confirmReq = try #require(await store.confirmUninstallPreview(previewID: previewID))
        #expect(store.careState.isConfirming == true)

        let staleRefusal = try CareActionResult(
            requestID: confirmReq,
            previewID: previewID,
            action: .uninstallConfirm,
            status: .refusedStalePreview,
            removedCount: 0,
            freedBytes: 0
        )
        try await ClientCareTestSupport.enqueueControl(.careActionResult(staleRefusal), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.isConfirming == false && store.careState.lastResult == staleRefusal
        }
        #expect(store.careState.uninstallPreview == nil)
        #expect(store.careState.pendingRequest == nil)
        #expect(store.careState.statusMessage != nil)

        await store.disconnect(reason: "test complete")
    }

    @Test("Care action result is ignored after entitlement expires before refresh completes")
    func careActionResultIgnoredAfterEntitlementExpiryBeforeRefresh() async throws {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let lockController = FaceIDLockController(
            authPort: CareAvailableBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let (store, transport) = try await ClientCareTestSupport.makeConnectedTwoHostCareStore(
            billingClient: billingClient,
            lockController: lockController
        )

        let req = try #require(await store.openCleanupSheet())
        let previewID = UUID()
        let preview = try ClientCareTestSupport.makeCleanupPreview(
            requestID: req,
            previewID: previewID,
            path: "~/Library/Caches/com.example/expiry.bin",
            sizeBytes: 1024
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.cleanup(preview)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.cleanupPreview?.previewID == previewID
        }

        let confirmReq = try #require(await store.confirmCleanupPreview(previewID: previewID))
        store.entitlementSnapshot = ClientEntitlementSnapshot(
            mode: .storeKitManaged,
            tier: .personalYearly,
            hasPendingPurchase: false,
            expiresAt: .distantPast
        )
        #expect(store.canControlHostCare == false)

        let doneResult = try CareActionResult(
            requestID: confirmReq,
            previewID: previewID,
            action: .cleanupConfirm,
            status: .done,
            removedCount: 1,
            freedBytes: 1024
        )
        try await ClientCareTestSupport.enqueueControl(.careActionResult(doneResult), on: transport)
        try await Task.sleep(for: .milliseconds(80))

        #expect(store.careState.lastResult == nil)
        #expect(store.careState.statusMessage == nil)
        #expect(store.careState.cleanupPreview?.previewID == previewID)

        await store.disconnect(reason: "test complete")
    }

    @Test("Delayed cleanup Cancel for an older preview refuses to close or cancel the newer preview")
    func staleCleanupCancelDoesNotCloseOrCancelNewerPreview() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()

        let req1 = try #require(await store.openCleanupSheet())
        let preview1ID = UUID()
        let preview1 = try ClientCareTestSupport.makeCleanupPreview(
            requestID: req1,
            previewID: preview1ID,
            path: "~/Library/Caches/com.example/old.bin",
            sizeBytes: 512
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.cleanup(preview1)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.cleanupPreview?.previewID == preview1ID
        }

        let req2 = try #require(await store.requestCleanupPreview())
        let preview2ID = UUID()
        let preview2 = try ClientCareTestSupport.makeCleanupPreview(
            requestID: req2,
            previewID: preview2ID,
            path: "~/Library/Caches/com.example/new.bin",
            sizeBytes: 1024
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.cleanup(preview2)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.cleanupPreview?.previewID == preview2ID
        }

        let closedStale = await store.closeCareSheet(expectedPreviewID: preview1ID)
        #expect(closedStale == false)
        #expect(store.activeCareSheet == .cleanup)
        #expect(store.careState.cleanupPreview?.previewID == preview2ID)
        let sentAfterStale = await ClientCareTestSupport.sentControlMessages(on: transport)
        #expect(!sentAfterStale.contains { msg in
            if case .cancelCarePreview = msg {
                return true
            }
            return false
        })

        let closedCurrent = await store.closeCareSheet(expectedPreviewID: preview2ID)
        #expect(closedCurrent == true)
        #expect(store.activeCareSheet == nil)
        let sentAfterCurrent = await ClientCareTestSupport.sentControlMessages(on: transport)
        #expect(sentAfterCurrent.contains { msg in
            if case let .cancelCarePreview(_, id, kind) = msg {
                return id == preview2ID && kind == .cleanup
            }
            return false
        })

        await store.disconnect(reason: "test complete")
    }

    @Test("Tier downgrade drops a queued closeCareSheet cancel before transmission")
    func tierDowngradeDropsQueuedCloseCancel() async throws {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let lockController = FaceIDLockController(
            authPort: CareAvailableBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let (store, transport) = try await ClientCareTestSupport.makeConnectedTwoHostCareStore(
            billingClient: billingClient,
            lockController: lockController
        )

        let req = try #require(await store.openCleanupSheet())
        let previewID = UUID()
        let preview = try ClientCareTestSupport.makeCleanupPreview(
            requestID: req,
            previewID: previewID,
            path: "~/Library/Caches/com.example/cancel-close.bin",
            sizeBytes: 512
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.cleanup(preview)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.cleanupPreview?.previewID == previewID
        }

        await transport.holdNextSend()
        let blocker = Task { await store.sendControlMessage(.ping(timestampMs: 11)) }
        try await ClientCareTestSupport.waitUntilCareCondition { await transport.isHoldingSend }

        let closeTask = Task { await store.closeCareSheet(expectedPreviewID: previewID) }
        await Task.yield()

        billingClient.setVerifiedProductIDs([])
        let downgradeTask = Task { await store.refreshEntitlement() }
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.activeHostAccessLevel == .readOnlyDueToTierLimit
        }
        await transport.releaseHeldSend()
        _ = await blocker.value
        _ = await closeTask.value
        await downgradeTask.value

        let sent = await ClientCareTestSupport.sentControlMessages(on: transport)
        #expect(!sent.contains { msg in
            if case .cancelCarePreview = msg { return true }
            return false
        })

        await store.disconnect(reason: "test complete")
    }

    @Test("Face ID lock drops a queued cancelCarePreview before transmission")
    func faceIDLockDropsQueuedPreviewCancel() async throws {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let lockController = FaceIDLockController(
            authPort: CareAvailableBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let (store, transport) = try await ClientCareTestSupport.makeConnectedTwoHostCareStore(
            billingClient: billingClient,
            lockController: lockController
        )

        _ = try #require(await store.openRemoveAppSheet())
        let sketch = try InstalledAppDescriptor(
            name: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            sizeBytes: 120_000_000,
            denialReason: nil
        )
        let req = try #require(await store.requestUninstallPreview(for: sketch))
        let previewID = UUID()
        let preview = try ClientCareTestSupport.makeSketchUninstallPreview(
            requestID: req,
            previewID: previewID
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.uninstall(preview)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.uninstallPreview?.previewID == previewID
        }

        await transport.holdNextSend()
        let blocker = Task { await store.sendControlMessage(.ping(timestampMs: 12)) }
        try await ClientCareTestSupport.waitUntilCareCondition { await transport.isHoldingSend }

        let cancelTask = Task { await store.cancelCarePreview(previewID: previewID) }
        await Task.yield()

        lockController.setLockEnabled(true)
        let lockTask = Task { await store.handleScenePhaseChange(.inactive) }
        try await ClientCareTestSupport.waitUntilCareCondition {
            lockController.shouldBlockVideoFrames && store.activeCareSheet == nil
        }
        await transport.releaseHeldSend()
        _ = await blocker.value
        _ = await cancelTask.value
        await lockTask.value

        let sent = await ClientCareTestSupport.sentControlMessages(on: transport)
        #expect(!sent.contains { msg in
            if case .cancelCarePreview = msg { return true }
            return false
        })

        await store.disconnect(reason: "test complete")
    }
}
