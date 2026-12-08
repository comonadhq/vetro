import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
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
        #expect(sent.contains(.confirmCarePreview(requestID: confirmReq, previewID: newPreviewID)))
        #expect(!sent.contains { msg in
            if case let .confirmCarePreview(_, id) = msg {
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
        #expect(store.careState.statusMessage?.contains("Removed 1 item") == true)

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

        let notice = ClientCareCopy.preservedDataNotice(for: preview.preservedData)
        #expect(notice.contains("documents"))
        #expect(notice.contains("containers"))
        #expect(notice.contains("caches"))

        let cancelReq = try #require(await store.cancelCarePreview(previewID: previewID))
        let sentAfterCancel = await sentControlMessages(on: transport)
        #expect(sentAfterCancel.contains(.cancelCarePreview(requestID: cancelReq, previewID: previewID)))
        #expect(store.careState.uninstallPreview == nil)

        let previewReq2 = try #require(await store.requestUninstallPreview(for: sketch))
        let previewID2 = UUID()
        let preview2 = try makeSketchUninstallPreview(requestID: previewReq2, previewID: previewID2)
        try await enqueueControl(.carePreview(.uninstall(preview2)), on: transport)
        try await waitUntilCareCondition { store.careState.uninstallPreview?.previewID == previewID2 }

        #expect(await store.confirmUninstallPreview(previewID: previewID) == nil)
        let confirmReq = try #require(await store.confirmUninstallPreview(previewID: previewID2))
        let sentAfterConfirm = await sentControlMessages(on: transport)
        #expect(sentAfterConfirm.contains(.confirmCarePreview(requestID: confirmReq, previewID: previewID2)))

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
        try await Task.sleep(for: .milliseconds(60))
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
        try await Task.sleep(for: .milliseconds(60))
        #expect(store.careState.uninstallPreview == nil)
        #expect(store.careState.statusMessage == nil)
        #expect(store.careState.isLoading == true)

        await store.disconnect(reason: "test complete")
    }
}

private extension ClientCareTests {
    func makeConnectedCareStore() async throws -> (WorkspaceStore, RecordingCareControlTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = RecordingCareControlTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["127.0.0.1:47810"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        _ = try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 47810))
        try await waitUntilCareCondition { store.connectionState.isConnected }
        return (store, transport)
    }

    func makeCleanupPreview(
        requestID: UUID,
        previewID: UUID,
        path: String,
        sizeBytes: UInt64
    ) throws -> CleanupPreviewPayload {
        let entry = try CleanupPreviewEntry(path: path, sizeBytes: sizeBytes, category: .userCaches)
        return try CleanupPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            entries: [entry],
            skippedEntries: [],
            totalBytes: sizeBytes,
            omittedEntryCount: 0,
            omittedSkippedCount: 0,
            didHitTimeLimit: false
        )
    }

    func makeSketchUninstallPreview(requestID: UUID, previewID: UUID) throws -> UninstallPreviewPayload {
        try UninstallPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            appName: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            bundleSizeBytes: 120_000_000,
            preservedData: [.documents, .containers, .caches]
        )
    }

    func enqueueControl(_ message: ControlMessage, on transport: RecordingCareControlTransport) async throws {
        try await transport.enqueueInbound(WireFrame(channel: .control, payload: message.encode()))
    }

    func sentControlMessages(on transport: RecordingCareControlTransport) async -> [ControlMessage] {
        await transport.sentControlMessages
    }

    func waitUntilCareCondition(_ predicate: @escaping @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(predicate())
    }
}

private actor RecordingCareControlTransport: ClientTransportSession {
    private(set) var sentControlMessages: [ControlMessage] = []
    private var inboundQueue: [WireFrame] = []
    private var receiveContinuation: CheckedContinuation<WireFrame, any Error>?
    private var initialFramesQueued = false

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "000-000"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        "000-000"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        "000-000"
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        if frame.channel == .control, let msg = try? ControlMessage.decode(frame.payload) {
            sentControlMessages.append(msg)
        }
    }

    func enqueueInbound(_ frame: WireFrame) {
        if let continuation = receiveContinuation {
            receiveContinuation = nil
            continuation.resume(returning: frame)
        } else {
            inboundQueue.append(frame)
        }
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !initialFramesQueued {
            initialFramesQueued = true
            let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
            let payload = (try? ControlMessage.welcome(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: "Studio Mac",
                displays: [display],
                inputEnabled: true
            ).encode()) ?? Data()
            if let frame = try? WireFrame(channel: .control, payload: payload) {
                inboundQueue.append(frame)
            }
            if let surfaceFrames = try? TestVideoEncoderHelper.makeInitialSurfaceFrames(display: display) {
                inboundQueue.append(contentsOf: surfaceFrames)
            }
        }
        if !inboundQueue.isEmpty {
            return inboundQueue.removeFirst()
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                receiveContinuation = continuation
            }
        } catch {
            throw .connectionClosed
        }
    }

    func close() async {
        receiveContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveContinuation = nil
    }
}
