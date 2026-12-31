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
    @Test("Free Up Space and Remove App send nothing when input is off or the plan ended [control:client-care-sheets]")
    func careActionsSendNothingInViewOnlyAndWithNoPlan() async throws {
        let (store, _) = try await makeConnectedCareStore()

        #expect(store.canControlHostCare == true)

        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: false)
        #expect(store.canControlHostCare == false)
        await store.openFreeUpSpace()
        #expect(await store.openRemoveAppSheet() == nil)
        #expect(store.activeCareSheet == nil)

        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
        store.entitlementSnapshot = .initial(for: .storeKitManaged)
        #expect(store.canControlHostCare == false)
        await store.openFreeUpSpace()
        #expect(await store.openRemoveAppSheet() == nil)
        #expect(store.activeCareSheet == nil)

        await store.disconnect(reason: "test complete")
    }

    @Test("When the Mac is locked, Remove App says why the app stays [control:client-remove-mac-locked]")
    func lockedMacKeepsTheApp() async throws {
        let (store, transport) = try await makeConnectedCareStore()
        let requestID = try #require(await store.openRemoveAppSheet())
        store.handleIncomingInputBlock(.screenLocked)
        try await enqueueControl(.careActionResult(CareActionResult(
            requestID: requestID,
            previewID: nil,
            action: .listApps,
            status: .refusedNotReady
        )), on: transport)
        try await waitUntilCareCondition { store.careState.statusMessage != nil }
        #expect(store.careState.statusMessage.map { String(localized: $0) }
            == "The Mac is locked, so the app stays on the Mac. Unlock it, then try again.")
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
        try await enqueueControl(.carePreview(preview), on: transport)
        try await waitUntilCareCondition { store.careState.uninstallPreview?.previewID == previewID }

        let notice = String(localized: ClientCareCopy.preservedDataNotice(for: preview.preservedData))
        #expect(notice.contains("documents"))
        #expect(notice.contains("containers"))
        #expect(notice.contains("caches"))

        let cancelReq = try #require(await store.cancelCarePreview(previewID: previewID))
        let sentAfterCancel = await sentControlMessages(on: transport)
        #expect(sentAfterCancel.contains(.cancelCarePreview(
            requestID: cancelReq,
            previewID: previewID
        )))
        #expect(store.careState.uninstallPreview == nil)

        let previewReq2 = try #require(await store.requestUninstallPreview(for: sketch))
        let previewID2 = UUID()
        let preview2 = try makeSketchUninstallPreview(requestID: previewReq2, previewID: previewID2)
        try await enqueueControl(.carePreview(preview2), on: transport)
        try await waitUntilCareCondition { store.careState.uninstallPreview?.previewID == previewID2 }

        #expect(await store.confirmUninstallPreview(previewID: previewID) == nil)
        let confirmReq = try #require(await store.confirmUninstallPreview(previewID: previewID2))
        let sentAfterConfirm = await sentControlMessages(on: transport)
        #expect(sentAfterConfirm.contains(.confirmCarePreview(
            requestID: confirmReq,
            previewID: previewID2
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

        let closedReq = try #require(await store.openRemoveAppSheet())
        await store.closeCareSheet()
        let latePreview = try makeSketchUninstallPreview(requestID: closedReq, previewID: UUID())
        try await enqueueControl(.carePreview(latePreview), on: transport)
        try await ClientCareTestSupport.waitUntilEarlierFramesHandled(on: transport, pingTimestamp: 901)
        #expect(store.careState.uninstallPreview == nil)

        let listReq = try #require(await store.openRemoveAppSheet())
        let wrongPreview = try makeSketchUninstallPreview(requestID: listReq, previewID: UUID())
        let unrelatedResult = try CareActionResult(
            requestID: UUID(),
            previewID: nil,
            action: .uninstallConfirm,
            status: .failed
        )
        try await enqueueControl(.carePreview(wrongPreview), on: transport)
        try await enqueueControl(.careActionResult(unrelatedResult), on: transport)
        try await ClientCareTestSupport.waitUntilEarlierFramesHandled(on: transport, pingTimestamp: 902)
        #expect(store.careState.uninstallPreview == nil)
        #expect(store.careState.statusMessage == nil)
        #expect(store.careState.isLoading == true)

        await store.disconnect(reason: "test complete")
    }

    @Test("The end of a plan and the app lock close a care sheet and drop its queued confirm", arguments: [true, false])
    func planEndAndLockDropAQueuedConfirm(planEnds: Bool) async throws {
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
        let queued = try await ClientCareTestSupport.openAppPreviewAndQueueConfirm(
            store: store,
            transport: transport,
            pingTimestamp: 1
        )

        billingClient.setVerifiedProductIDs([])
        if !planEnds {
            #expect(lockController.enableLock())
        }
        let end = Task {
            planEnds ? await store.refreshEntitlement() : await store.handleScenePhaseChange(.background)
        }
        try await waitUntilCareCondition { !store.canControlHostCare && store.activeCareSheet == nil }
        await transport.releaseHeldSend()
        _ = await queued.blocker.value
        _ = await queued.confirm.value
        await end.value

        let sent = await sentControlMessages(on: transport)
        #expect(sent.contains(.ping(timestampMs: 1)))
        #expect(!sent.contains { if case .confirmCarePreview = $0 { true } else { false } })
        await store.disconnect(reason: "test complete")
    }

    @Test("Failed care send clears pending state and surfaces error instead of hanging")
    func failedCareSendClearsPendingStateAndShowsError() async throws {
        let (store, transport) = try await makeConnectedCareStore()

        await transport.failNextSend()
        #expect(await store.openRemoveAppSheet() == nil)
        #expect(store.careState.isLoading == false)
        #expect(store.careState.isConfirming == false)
        #expect(store.careState.pendingRequest == nil)
        #expect(store.careState.statusMessage != nil)

        let previewID = try await ClientCareTestSupport.openAppPreview(store: store, transport: transport)
        await transport.failNextSend()
        #expect(await store.confirmUninstallPreview(previewID: previewID) == nil)
        #expect(store.careState.isConfirming == false)
        #expect(store.careState.pendingRequest == nil)
        #expect(store.careState.statusMessage != nil)
        #expect(store.careState.uninstallPreview?.previewID == previewID)

        await store.disconnect(reason: "test complete")
    }
}

private extension ClientCareTests {
    func makeConnectedCareStore() async throws -> (WorkspaceStore, RecordingCareControlTransport) {
        try await ClientCareTestSupport.makeConnectedCareStore()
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
    @Test("A timed-out app list says so and does not say that there are no apps")
    func timedOutAppListSaysSo() async throws {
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

        await store.disconnect(reason: "test complete")
    }
}
