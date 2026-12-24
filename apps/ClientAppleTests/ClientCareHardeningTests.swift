import CoreProtocol
import CryptoNoise
import Foundation
import SwiftUI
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

        let previewID = try await ClientCareTestSupport.openAppPreview(store: store, transport: transport)

        let confirmReq = try #require(await store.confirmUninstallPreview(previewID: previewID))
        store.entitlementSnapshot = ClientEntitlementSnapshot(
            mode: .storeKitManaged,
            plan: .yearly(endsAt: .distantPast),
            hasPendingPurchase: false
        )
        #expect(store.canControlHostCare == false)

        let doneResult = try CareActionResult(
            requestID: confirmReq,
            previewID: previewID,
            action: .uninstallConfirm,
            status: .done,
            removedCount: 1
        )
        try await ClientCareTestSupport.enqueueControl(.careActionResult(doneResult), on: transport)
        try await ClientCareTestSupport.waitUntilEarlierFramesHandled(on: transport, pingTimestamp: 901)

        #expect(store.careState.lastResult == nil)
        #expect(store.careState.statusMessage == nil)
        #expect(store.careState.uninstallPreview?.previewID == previewID)

        await store.disconnect(reason: "test complete")
    }

    @Test("A late Cancel for an older preview refuses to close or cancel the newer preview")
    func staleCancelDoesNotCloseOrCancelNewerPreview() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()

        let preview1ID = try await ClientCareTestSupport.openAppPreview(store: store, transport: transport)
        let preview2ID = try await ClientCareTestSupport.openAppPreview(store: store, transport: transport)

        let closedStale = await store.closeCareSheet(expectedPreviewID: preview1ID)
        #expect(closedStale == false)
        #expect(store.activeCareSheet == .removeApp)
        #expect(store.careState.uninstallPreview?.previewID == preview2ID)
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
                return id == preview2ID && kind == .uninstall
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

        let previewID = try await ClientCareTestSupport.openAppPreview(store: store, transport: transport)

        await transport.holdNextSend()
        let blocker = Task { await store.sendControlMessage(.ping(timestampMs: 11)) }
        try await ClientCareTestSupport.waitUntilCareCondition { await transport.isHoldingSend }

        let closeTask = Task { await store.closeCareSheet(expectedPreviewID: previewID) }
        await Task.yield()

        billingClient.setVerifiedProductIDs([])
        let downgradeTask = Task { await store.refreshEntitlement() }
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.connectionState == .disconnected
        }
        await transport.releaseHeldSend()
        _ = await blocker.value
        _ = await closeTask.value
        await downgradeTask.value

        let sent = await ClientCareTestSupport.sentControlMessages(on: transport)
        #expect(!sent.contains { msg in
            if case .cancelCarePreview = msg {
                return true
            }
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

        lockController.enableLock()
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
            if case .cancelCarePreview = msg {
                return true
            }
            return false
        })

        await store.disconnect(reason: "test complete")
    }

    @Test("Repeated closeCareSheet calls leave the first queued cancel intact")
    func repeatedCloseCareSheetLeavesFirstQueuedCancelIntact() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()

        let previewID = try await ClientCareTestSupport.openAppPreview(store: store, transport: transport)

        await transport.holdNextSend()
        let blocker = Task { await store.sendControlMessage(.ping(timestampMs: 21)) }
        try await ClientCareTestSupport.waitUntilCareCondition { await transport.isHoldingSend }

        let firstClose = Task { await store.closeCareSheet(expectedPreviewID: previewID) }
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.activeCareSheet == nil
        }
        let secondClose = await store.closeCareSheet()
        #expect(secondClose == false)

        await transport.releaseHeldSend()
        _ = await blocker.value
        #expect(await firstClose.value == true)

        let sent = await ClientCareTestSupport.sentControlMessages(on: transport)
        #expect(sent.contains { msg in
            if case let .cancelCarePreview(_, id, kind) = msg {
                return id == previewID && kind == .uninstall
            }
            return false
        })

        await store.disconnect(reason: "test complete")
    }

    @Test("A confirm that does not leave the phone keeps the preview and says so")
    func failedConfirmSendShowsErrorBannerBesideRetainedPreview() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()

        _ = try #require(await store.openRemoveAppSheet())
        let sketch = try InstalledAppDescriptor(
            name: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            sizeBytes: 120_000_000,
            denialReason: nil
        )
        let uninstallReq = try #require(await store.requestUninstallPreview(for: sketch))
        let uninstallID = UUID()
        let uninstallPreview = try ClientCareTestSupport.makeSketchUninstallPreview(
            requestID: uninstallReq,
            previewID: uninstallID
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.uninstall(uninstallPreview)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.uninstallPreview?.previewID == uninstallID
        }
        await transport.failNextSend()
        #expect(await store.confirmUninstallPreview(previewID: uninstallID) == nil)
        let uninstallText = try await renderedVisibleText(
            for: RemoveAppSheetView(store: store, hostName: "Studio Mac") {}
        )
        #expect(uninstallText.contains("Sketch"))
        #expect(uninstallText.contains("Move Sketch to Trash"))
        #expect(uninstallText.contains("The Mac did not get the request. Try again."))

        await store.disconnect(reason: "test complete")
    }

    func renderedVisibleText(for view: some View) async throws -> String {
        try await recognizeRenderedLines(in: view).map(\.text).joined(separator: " ")
    }
}
