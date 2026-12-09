import CoreProtocol
import CryptoNoise
import Foundation
import SwiftUI
import Testing
import UIKit
import Vision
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

        let req = try #require(await store.openCleanupSheet())
        let previewID = UUID()
        let preview = try ClientCareTestSupport.makeCleanupPreview(
            requestID: req,
            previewID: previewID,
            path: "~/Library/Caches/com.example/double-close.bin",
            sizeBytes: 512
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.cleanup(preview)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.cleanupPreview?.previewID == previewID
        }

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
                return id == previewID && kind == .cleanup
            }
            return false
        })

        await store.disconnect(reason: "test complete")
    }

    @Test("Failed confirm send renders the error banner beside the retained preview in both care sheets")
    func failedConfirmSendShowsErrorBannerBesideRetainedPreview() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()

        let cleanupReq = try #require(await store.openCleanupSheet())
        let cleanupID = UUID()
        let cleanupPreview = try ClientCareTestSupport.makeCleanupPreview(
            requestID: cleanupReq,
            previewID: cleanupID,
            path: "~/Library/Caches/com.example/retry.bin",
            sizeBytes: 2048
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.cleanup(cleanupPreview)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.cleanupPreview?.previewID == cleanupID
        }
        await transport.failNextSend()
        #expect(await store.confirmCleanupPreview(previewID: cleanupID) == nil)
        let cleanupText = try await renderedVisibleText(
            for: CleanupSheetView(store: store, hostName: "Studio Mac") {}
        )
        #expect(cleanupText.contains("Space to Free"))
        #expect(cleanupText.contains("Could not send request to this Mac."))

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
        #expect(uninstallText.contains("Could not send request to this Mac."))

        await store.disconnect(reason: "test complete")
    }

    @Test("Cleanup confirm result renders skipped entries and omitted count after preview clears")
    func cleanupConfirmResultRendersSkippedEntriesAndOmittedCount() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()

        let req = try #require(await store.openCleanupSheet())
        let previewID = UUID()
        let preview = try ClientCareTestSupport.makeCleanupPreview(
            requestID: req,
            previewID: previewID,
            path: "~/Library/Caches/com.example/keep.bin",
            sizeBytes: 2048
        )
        try await ClientCareTestSupport.enqueueControl(.carePreview(.cleanup(preview)), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.cleanupPreview?.previewID == previewID
        }

        let confirmReq = try #require(await store.confirmCleanupPreview(previewID: previewID))
        let partialResult = try CareActionResult(
            requestID: confirmReq,
            previewID: previewID,
            action: .cleanupConfirm,
            status: .partial,
            removedCount: 1,
            freedBytes: 2048,
            skippedEntries: [
                CareSkippedEntry(path: "~/Library/Caches/com.example/locked.bin", reason: .permissionDenied)
            ],
            omittedSkippedCount: 2
        )
        try await ClientCareTestSupport.enqueueControl(.careActionResult(partialResult), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition {
            store.careState.cleanupPreview == nil && store.careState.lastResult == partialResult
        }

        let visibleText = try await renderedVisibleText(
            for: CleanupSheetView(store: store, hostName: "Studio Mac") {}
        )
        #expect(visibleText.contains("Skipped Paths"))
        #expect(visibleText.contains("locked.bin"))
        #expect(visibleText.contains("Permission denied by macOS"))
        #expect(visibleText.contains("2 more protected or unreadable paths skipped."))

        await store.disconnect(reason: "test complete")
    }

    #if DEBUG
        @Test("Screen export care fixtures render populated cleanup and app previews")
        func careScreenFixturesRenderPopulatedPreviews() async throws {
            let cleanupText = try await renderedVisibleText(for: CareFixture.cleanupPreview)
            #expect(cleanupText.contains("Space to Free"))
            #expect(cleanupText.contains("com.figma.Desktop"))

            let appText = try await renderedVisibleText(for: CareFixture.appPreview)
            #expect(appText.contains("Sketch"))
            #expect(appText.contains("Move Sketch to Trash"))
        }
    #endif

    private func renderedVisibleText(for view: some View) async throws -> String {
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let controller = UIHostingController(rootView: view)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
            let image = renderer.image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let cgImage = try #require(image.cgImage)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: cgImage).perform([request])
            return (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ")
        }
    }
}
