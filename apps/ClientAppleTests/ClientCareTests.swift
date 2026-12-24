import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

@Suite("Client Care Cleanup and Remove App Sheet Tests")
@MainActor
struct ClientCareTests {
    @Test("More hides Clear Caches and Remove App when input is off or tier-limited [control:client-care-sheets]")
    func careActionsHiddenInViewOnlyAndTierLimit() async throws {
        let (store, _) = try await makeConnectedCareStore()

        #expect(store.canControlHostCare == true)

        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: false)
        #expect(store.canControlHostCare == false)
        #expect(await store.openCleanupSheet() == nil)
        #expect(await store.openRemoveAppSheet() == nil)

        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
        store.activeHostAccessLevel = .readOnlyDueToTierLimit
        #expect(store.canControlHostCare == false)
        #expect(await store.openCleanupSheet() == nil)
        #expect(await store.openRemoveAppSheet() == nil)

        await store.disconnect(reason: "test complete")
    }

    @Test("Cleanup sheet replaces older previews and confirms exact newest preview ID")
    func cleanupSheetReplacesOlderPreviewAndConfirmsNewestID() async throws {
        let (store, transport) = try await makeConnectedCareStore()

        let req1 = try #require(await store.openCleanupSheet())
        #expect(store.activeCareSheet == .cleanup)
        #expect(store.careState.isLoading == true)

        let oldPreviewID = UUID()
        let oldPreview = try makeCleanupPreview(
            requestID: req1,
            previewID: oldPreviewID,
            path: "~/Library/Caches/com.example/old.bin",
            sizeBytes: 1024
        )
        try await enqueueControl(.carePreview(.cleanup(oldPreview)), on: transport)
        try await waitUntilCareCondition { store.careState.cleanupPreview?.previewID == oldPreviewID }

        let req2 = try #require(await store.requestCleanupPreview())
        let newPreviewID = UUID()
        let newPreview = try makeCleanupPreview(
            requestID: req2,
            previewID: newPreviewID,
            path: "~/Library/Caches/com.example/new.bin",
            sizeBytes: 4096
        )
        try await enqueueControl(.carePreview(.cleanup(newPreview)), on: transport)
        try await waitUntilCareCondition { store.careState.cleanupPreview?.previewID == newPreviewID }

        #expect(await store.confirmCleanupPreview(previewID: oldPreviewID) == nil)
        let confirmReq = try #require(await store.confirmCleanupPreview(previewID: newPreviewID))
        let sent = await sentControlMessages(on: transport)
        #expect(sent.contains(.confirmCarePreview(requestID: confirmReq, previewID: newPreviewID, kind: .cleanup)))
        #expect(!sent.contains { msg in
            if case let .confirmCarePreview(_, id, _) = msg {
                return id == oldPreviewID
            }
            return false
        })

        let doneResult = try CareActionResult(
            requestID: confirmReq,
            previewID: newPreviewID,
            action: .cleanupConfirm,
            status: .done,
            removedCount: 1,
            freedBytes: 4096
        )
        try await enqueueControl(.careActionResult(doneResult), on: transport)
        try await waitUntilCareCondition {
            store.careState.cleanupPreview == nil && store.careState.lastResult == doneResult
        }
        #expect(store.careState.statusMessage.map { String(localized: $0).contains("Removed 1 item") } == true)

        await store.disconnect(reason: "test complete")
    }

    @Test("Remove App lists apps, previews bundle with preserved-data notice, confirms or cancels exact preview ID")
    func removeAppFlowPreviewsConfirmsAndCancels() async throws {
        let (store, transport) = try await makeConnectedCareStore()

        let listReq = try #require(await store.openRemoveAppSheet())
        #expect(store.activeCareSheet == .removeApp)

        let sketch = try InstalledAppDescriptor(
            name: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            sizeBytes: 120_000_000,
            denialReason: nil
        )
        let appList = try CareAppList(requestID: listReq, apps: [sketch], omittedAppCount: 0, didHitTimeLimit: false)
        try await enqueueControl(.careAppList(appList), on: transport)
        try await waitUntilCareCondition { store.careState.installedApps == appList }

        let previewReq = try #require(await store.requestUninstallPreview(for: sketch))
        let previewID = UUID()
        let preview = try makeSketchUninstallPreview(requestID: previewReq, previewID: previewID)
        try await enqueueControl(.carePreview(.uninstall(preview)), on: transport)
        try await waitUntilCareCondition { store.careState.uninstallPreview?.previewID == previewID }

        let notice = String(localized: ClientCareCopy.preservedDataNotice(for: preview.preservedData))
        #expect(notice.contains("documents"))
        #expect(notice.contains("containers"))
        #expect(notice.contains("caches"))

        let cancelReq = try #require(await store.cancelCarePreview(previewID: previewID))
        let sentAfterCancel = await sentControlMessages(on: transport)
        #expect(sentAfterCancel.contains(.cancelCarePreview(
            requestID: cancelReq,
            previewID: previewID,
            kind: .uninstall
        )))
        #expect(store.careState.uninstallPreview == nil)

        let previewReq2 = try #require(await store.requestUninstallPreview(for: sketch))
        let previewID2 = UUID()
        let preview2 = try makeSketchUninstallPreview(requestID: previewReq2, previewID: previewID2)
        try await enqueueControl(.carePreview(.uninstall(preview2)), on: transport)
        try await waitUntilCareCondition { store.careState.uninstallPreview?.previewID == previewID2 }

        #expect(await store.confirmUninstallPreview(previewID: previewID) == nil)
        let confirmReq = try #require(await store.confirmUninstallPreview(previewID: previewID2))
        let sentAfterConfirm = await sentControlMessages(on: transport)
        #expect(sentAfterConfirm.contains(.confirmCarePreview(
            requestID: confirmReq,
            previewID: previewID2,
            kind: .uninstall
        )))

        let doneResult = try CareActionResult(
            requestID: confirmReq,
            previewID: previewID2,
            action: .uninstallConfirm,
            status: .done,
            removedCount: 1,
            freedBytes: 0
        )
        try await enqueueControl(.careActionResult(doneResult), on: transport)
        try await waitUntilCareCondition { store.careState.installedApps?.apps.isEmpty == true }

        await store.disconnect(reason: "test complete")
    }

    @Test("Late or mismatched care replies cannot restore cleared previews or overwrite active sheet status")
    func lateOrMismatchedCareRepliesAreIgnored() async throws {
        let (store, transport) = try await makeConnectedCareStore()

        let req1 = try #require(await store.openCleanupSheet())
        await store.closeCareSheet()

        let latePreview = try makeCleanupPreview(
            requestID: req1,
            previewID: UUID(),
            path: "~/Library/Caches/com.example/late.bin",
            sizeBytes: 512
        )
        try await enqueueControl(.carePreview(.cleanup(latePreview)), on: transport)
        try await ClientCareTestSupport.waitUntilEarlierFramesHandled(on: transport, pingTimestamp: 901)
        #expect(store.careState.cleanupPreview == nil)

        let req2 = try #require(await store.openCleanupSheet())
        let wrongTypePreview = try makeSketchUninstallPreview(requestID: req2, previewID: UUID())
        let unrelatedResult = try CareActionResult(
            requestID: UUID(),
            previewID: nil,
            action: .uninstallConfirm,
            status: .failed
        )
        try await enqueueControl(.carePreview(.uninstall(wrongTypePreview)), on: transport)
        try await enqueueControl(.careActionResult(unrelatedResult), on: transport)
        try await ClientCareTestSupport.waitUntilEarlierFramesHandled(on: transport, pingTimestamp: 902)
        #expect(store.careState.uninstallPreview == nil)
        #expect(store.careState.statusMessage == nil)
        #expect(store.careState.isLoading == true)

        await store.disconnect(reason: "test complete")
    }

    @Test("Tier downgrade and Face ID lock clear care sheet and drop queued confirm")
    func tierDowngradeAndFaceIDLockClearCareAndDropQueuedConfirm() async throws {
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

        let first = try await ClientCareTestSupport.openCleanupAndQueueConfirm(
            store: store,
            transport: transport,
            path: "~/Library/Caches/com.example/a.bin",
            pingTimestamp: 1
        )
        billingClient.setVerifiedProductIDs([])
        let downgradeTask = Task { await store.refreshEntitlement() }
        try await waitUntilCareCondition {
            store.activeHostAccessLevel == .readOnlyDueToTierLimit && store.activeCareSheet == nil
        }
        await transport.releaseHeldSend()
        _ = await first.blocker.value
        _ = await first.confirm.value
        await downgradeTask.value

        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        await store.refreshEntitlement()
        let second = try await ClientCareTestSupport.openCleanupAndQueueConfirm(
            store: store,
            transport: transport,
            path: "~/Library/Caches/com.example/b.bin",
            pingTimestamp: 2
        )
        lockController.enableLock()
        let lockTask = Task { await store.handleScenePhaseChange(.inactive) }
        try await waitUntilCareCondition {
            lockController.shouldBlockVideoFrames && store.activeCareSheet == nil
        }
        await transport.releaseHeldSend()
        _ = await second.blocker.value
        _ = await second.confirm.value
        await lockTask.value

        let sent = await sentControlMessages(on: transport)
        #expect(!sent.contains { msg in
            if case .confirmCarePreview = msg {
                return true
            }
            return false
        })

        await store.disconnect(reason: "test complete")
    }

    @Test("Failed care send clears pending state and surfaces error instead of hanging")
    func failedCareSendClearsPendingStateAndShowsError() async throws {
        let (store, transport) = try await makeConnectedCareStore()

        await transport.failNextSend()
        #expect(await store.openCleanupSheet() == nil)
        #expect(store.careState.isLoading == false)
        #expect(store.careState.isConfirming == false)
        #expect(store.careState.pendingRequest == nil)
        #expect(store.careState.statusMessage != nil)

        let req = try #require(await store.requestCleanupPreview())
        let previewID = UUID()
        let preview = try makeCleanupPreview(
            requestID: req,
            previewID: previewID,
            path: "~/Library/Caches/com.example/retry.bin",
            sizeBytes: 2048
        )
        try await enqueueControl(.carePreview(.cleanup(preview)), on: transport)
        try await waitUntilCareCondition { store.careState.cleanupPreview?.previewID == previewID }

        await transport.failNextSend()
        #expect(await store.confirmCleanupPreview(previewID: previewID) == nil)
        #expect(store.careState.isConfirming == false)
        #expect(store.careState.pendingRequest == nil)
        #expect(store.careState.statusMessage != nil)
        #expect(store.careState.cleanupPreview?.previewID == previewID)

        await store.disconnect(reason: "test complete")
    }
}

private extension ClientCareTests {
    func makeConnectedCareStore() async throws -> (WorkspaceStore, RecordingCareControlTransport) {
        try await ClientCareTestSupport.makeConnectedCareStore()
    }

    func makeCleanupPreview(
        requestID: UUID,
        previewID: UUID,
        path: String,
        sizeBytes: UInt64
    ) throws -> CleanupPreviewPayload {
        try ClientCareTestSupport.makeCleanupPreview(
            requestID: requestID,
            previewID: previewID,
            path: path,
            sizeBytes: sizeBytes
        )
    }

    func makeSketchUninstallPreview(requestID: UUID, previewID: UUID) throws -> UninstallPreviewPayload {
        try ClientCareTestSupport.makeSketchUninstallPreview(requestID: requestID, previewID: previewID)
    }

    func enqueueControl(_ message: ControlMessage, on transport: RecordingCareControlTransport) async throws {
        try await ClientCareTestSupport.enqueueControl(message, on: transport)
    }

    func sentControlMessages(on transport: RecordingCareControlTransport) async -> [ControlMessage] {
        await ClientCareTestSupport.sentControlMessages(on: transport)
    }

    func waitUntilCareCondition(_ predicate: @escaping @MainActor () async -> Bool) async throws {
        try await ClientCareTestSupport.waitUntilCareCondition(predicate)
    }
}

extension ClientCareTests {
    @Test("Timed-out app list and cleanup preview render timeout state instead of definitive empty copy")
    func timedOutAppListAndCleanupPreviewRenderTimeoutState() async throws {
        let (store, transport) = try await makeConnectedCareStore()

        let partialReq = try #require(await store.openRemoveAppSheet())
        let sketch = try InstalledAppDescriptor(
            name: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            sizeBytes: 120_000_000,
            denialReason: nil
        )
        let partialList = try CareAppList(
            requestID: partialReq,
            apps: [sketch],
            omittedAppCount: 2,
            didHitTimeLimit: true
        )
        try await enqueueControl(.careAppList(partialList), on: transport)
        try await waitUntilCareCondition { store.careState.installedApps == partialList }
        let partialText =
            try await renderedVisibleText(for: RemoveAppSheetView(store: store, hostName: "Studio Mac") {})
        #expect(partialText.contains("Sketch"))
        #expect(partialText.contains("Scan stopped at the 5-second limit."))
        #expect(partialText.contains("2 more apps omitted for size limit."))

        let emptyListReq = try #require(await store.requestCareAppList())
        let emptyList = try CareAppList(requestID: emptyListReq, apps: [], omittedAppCount: 0, didHitTimeLimit: true)
        try await enqueueControl(.careAppList(emptyList), on: transport)
        try await waitUntilCareCondition { store.careState.installedApps == emptyList }
        let emptyListText =
            try await renderedVisibleText(for: RemoveAppSheetView(store: store, hostName: "Studio Mac") {})
        #expect(emptyListText.contains("Scan Timed Out"))
        #expect(emptyListText.contains("Scan stopped at the 5-second limit."))
        #expect(!emptyListText.contains("No Apps Found"))

        let cleanupReq = try #require(await store.openCleanupSheet())
        let emptyCleanup = try CleanupPreviewPayload(
            requestID: cleanupReq,
            previewID: UUID(),
            entries: [],
            skippedEntries: [],
            totalBytes: 0,
            omittedEntryCount: 0,
            omittedSkippedCount: 0,
            didHitTimeLimit: true
        )
        try await enqueueControl(.carePreview(.cleanup(emptyCleanup)), on: transport)
        try await waitUntilCareCondition { store.careState.cleanupPreview == emptyCleanup }
        let emptyCleanupText = try await renderedVisibleText(for: CleanupSheetView(
            store: store,
            hostName: "Studio Mac"
        ) {})
        #expect(emptyCleanupText.contains("Scan Timed Out"))
        #expect(!emptyCleanupText.contains("Nothing to Clear"))

        await store.disconnect(reason: "test complete")
    }
}
