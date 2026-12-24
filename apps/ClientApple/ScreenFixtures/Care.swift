#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum CareFixture: View {
        case cleanupPreview
        case appPreview

        var body: some View {
            CareFixtureScreen(kind: self)
        }
    }

    private struct CareFixtureScreen: View {
        let kind: CareFixture
        @State private var store: WorkspaceStore

        init(kind: CareFixture) {
            self.kind = kind
            let backend = InMemoryClientKeychainBackend()
            let store = WorkspaceStore(
                hostStore: PairedHostStore(backend: backend),
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: [DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)],
                hostInputEnabled: true
            )
            switch kind {
            case .cleanupPreview:
                Self.seedCleanupPreview(on: store)
            case .appPreview:
                Self.seedUninstallPreview(on: store)
            }
            _store = State(initialValue: store)
        }

        var body: some View {
            switch kind {
            case .cleanupPreview:
                CleanupSheetView(store: store, hostName: "Studio Mac") {}
            case .appPreview:
                RemoveAppSheetView(store: store, hostName: "Studio Mac") {}
            }
        }

        private static func seedCleanupPreview(on store: WorkspaceStore) {
            let requestID = UUID()
            guard let entry1 = try? CleanupPreviewEntry(
                      path: "~/Library/Caches/com.figma.Desktop/GPUCache/data_3",
                      sizeBytes: 184_549_376,
                      category: .userCaches
                  ),
                  let entry2 = try? CleanupPreviewEntry(
                      path: "~/Library/Caches/com.spotify.client/Storage/cache.db",
                      sizeBytes: 96_468_992,
                      category: .userCaches
                  ),
                  let entry3 = try? CleanupPreviewEntry(
                      path: "~/Library/Logs/DiagnosticReports/BuildTool.log",
                      sizeBytes: 12_582_912,
                      category: .userLogs
                  ),
                  let skipped = try? CareSkippedEntry(
                      path: "~/Library/Caches/com.apple.Safari",
                      reason: .appleOwnedPath
                  ),
                  let preview = try? CleanupPreviewPayload(
                      requestID: requestID,
                      previewID: UUID(),
                      entries: [entry1, entry2, entry3],
                      skippedEntries: [skipped],
                      totalBytes: entry1.sizeBytes + entry2.sizeBytes + entry3.sizeBytes,
                      omittedEntryCount: 0,
                      omittedSkippedCount: 0,
                      didHitTimeLimit: false
                  )
            else {
                preconditionFailure("Invalid care fixture")
            }
            store.productivity.care.activeSheet = .cleanup
            store.productivity.care.pendingRequest = .cleanupPreview(requestID: requestID)
            store.handleIncomingCarePreview(.cleanup(preview))
        }

        private static func seedUninstallPreview(on store: WorkspaceStore) {
            let requestID = UUID()
            guard let preview = try? UninstallPreviewPayload(
                requestID: requestID,
                previewID: UUID(),
                appName: "Sketch",
                bundleID: "com.bohemiancoding.sketch3",
                bundlePath: "/Applications/Sketch.app",
                bundleSizeBytes: 248_512_512,
                preservedData: [.documents, .containers, .caches]
            ) else {
                preconditionFailure("Invalid care fixture")
            }
            store.productivity.care.activeSheet = .removeApp
            store.productivity.care.pendingRequest = .uninstallPreview(requestID: requestID)
            store.handleIncomingCarePreview(.uninstall(preview))
        }
    }
#endif
