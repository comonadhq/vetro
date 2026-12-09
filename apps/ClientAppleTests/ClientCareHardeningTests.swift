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
}
