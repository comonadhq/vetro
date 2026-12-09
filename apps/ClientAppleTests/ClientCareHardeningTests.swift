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
}
