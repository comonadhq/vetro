#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum CareFixture: CaseIterable, View {
        case scan
        case list
        case home
        case group
        case cleaning
        case result
        case partialResult
        case tooOld
        case oldMac
        case appPreview

        var body: some View {
            MadeOnce { CareFixtureScreen(kind: self) }
        }
    }

    private struct CareFixtureScreen: View {
        let kind: CareFixture
        @State private var store: WorkspaceStore

        init(kind: CareFixture) {
            self.kind = kind
            let store = CareFixtureStore.make(isMacCurrent: kind != .oldMac)
            if kind == .appPreview {
                CareFixtureStore.seedUninstallPreview(on: store)
            } else {
                store.productivity.cleanup.isSheetOpen = true
                store.productivity.cleanup.openGroup = kind == .group ? .packageCaches : nil
                store.productivity.cleanup.model = CleanupFixtureModel.make(kind)
            }
            _store = State(initialValue: store)
        }

        var body: some View {
            if kind == .appPreview {
                RemoveAppSheetView(store: store, hostName: "Studio Mac") {}
            } else {
                FreeUpSpaceSheetView(store: store, hostName: "Studio Mac", onOpenMacUpdate: {}, onDismiss: {})
            }
        }
    }

    enum CareFixtureStore {
        @MainActor
        static func make(isMacCurrent: Bool = true) -> WorkspaceStore {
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
            let welcome = WelcomePayload(
                hostName: "Studio Mac",
                displays: [],
                inputEnabled: true,
                features: isMacCurrent ? .v1Baseline : .v1Baseline.subtracting(.groupedCleanup)
            )
            do {
                var machine = SessionStateMachine(role: .client, requiresNegotiation: true)
                try machine.completeHandshake(peerID: "Studio Mac", inputEnabled: true)
                _ = try machine.handleIncomingFrame(
                    WireFrame(channel: .control, payload: ControlMessage.welcome(welcome).encode())
                )
                store.sessionStateMachine = machine
            } catch {
                preconditionFailure("Invalid care fixture: \(error)")
            }
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: [DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)],
                hostInputEnabled: true
            )
            return store
        }

        @MainActor
        static func seedUninstallPreview(on store: WorkspaceStore) {
            let requestID = UUID()
            guard let preview = try? UninstallPreviewPayload(
                requestID: requestID,
                previewID: UUID(),
                appName: "Sample App",
                bundleID: "com.example.sample",
                bundlePath: "/Applications/Sample App.app",
                bundleSizeBytes: 248_512_512,
                preservedData: [.documents, .containers, .caches]
            ) else {
                preconditionFailure("Invalid care fixture")
            }
            store.productivity.care.isSheetOpen = true
            store.productivity.care.pendingRequest = .uninstallPreview(requestID: requestID)
            store.handleIncomingCarePreview(preview)
        }
    }

    enum CleanupFixtureModel {
        static func make(_ kind: CareFixture) -> CleanupModel {
            do {
                return try model(kind)
            } catch {
                preconditionFailure("Invalid cleanup fixture: \(error)")
            }
        }

        private static func model(_ kind: CareFixture) throws -> CleanupModel {
            var model = CleanupModel()
            guard kind != .oldMac else {
                return model
            }
            model.startScan()
            let groups = try kind == .home ? homeGroups() : allGroups()
            for group in kind == .scan ? groups.prefix(2) : groups[...] {
                model.receive(.group(group))
            }
            guard kind != .scan else {
                return model
            }
            try model.receive(.ready(previewID: UUID(), disk: disk(212)))
            model.toggle(.oldInstallers)
            model.toggle(1, in: .packageCaches)
            switch kind {
            case .home:
                model.toggle(.appLeftovers)
            case .tooOld:
                model.ageOut()
            case .cleaning:
                model.startCleaning()
                try model.receive(CleanupProgress(
                    kind: .buildData,
                    doneItems: 5,
                    totalItems: 12,
                    removedBytes: 6_400_000_000
                ))
            case .result, .partialResult:
                model.startCleaning()
                try model.finish(result(isPartial: kind == .partialResult))
            case .scan, .list, .group, .oldMac, .appPreview:
                break
            }
            return model
        }

        private static func disk(_ gigabytes: UInt64) throws -> CleanupDiskSpace {
            try CleanupDiskSpace(availableBytes: gigabytes * 1_000_000_000, totalBytes: 994_000_000_000)
        }

        private static func homeGroups() throws -> [CleanupGroup] {
            let kinds: [CleanupGroupKind] = [.cachesAndLogs, .oldInstallers, .appLeftovers, .largeFiles]
            return try allGroups().filter { kinds.contains($0.kind) }
        }

        private static func allGroups() throws -> [CleanupGroup] {
            let xcode = "~/Library/Developer/Xcode"
            let mail = try CareSkippedEntry(path: "~/Library/Caches/com.example.mail", reason: .runningApp)
            let safari = try CareSkippedEntry(path: "~/Library/Caches/com.apple.Safari", reason: .appleOwnedPath)
            let pip = try CareSkippedEntry(path: "~/Library/Caches/pip", reason: .inUse)
            let caches = try [
                item("~/Library/Caches/com.example.music", 2900),
                item("~/Library/Caches/org.example.reader", 1100),
                item("~/Library/Logs/Editor", 210)
            ]
            let packages = try [
                item("~/Library/Caches/Homebrew", 1100),
                item("~/.npm/_cacache", 700),
                item("~/go/pkg/mod", 240)
            ]
            let simulator = try item("~/Library/Developer/CoreSimulator/Devices/A", 9600, label: "iPhone 17, iOS 26.4")
            return try [
                group(.cachesAndLogs, caches, skipped: [mail, safari]),
                group(.buildData, [
                    item("\(xcode)/DerivedData/Weather-x", 5200, label: "Weather"),
                    item("\(xcode)/DerivedData/Garden-x", 1700, label: "Garden")
                ]),
                group(.packageCaches, packages, skipped: [pip]),
                group(.deviceSupport, [
                    item("\(xcode)/iOS DeviceSupport/iPhone17,1 26.1 (23B85)", 6100),
                    item("\(xcode)/iOS DeviceSupport/iPhone16,2 25.4 (22E240)", 5400)
                ]),
                group(.simulators, [simulator]),
                CleanupGroup(kind: .trash, content: .needsFullDiskAccess),
                group(.oldInstallers, [
                    item("~/Downloads/Editor 4.2.dmg", 2400),
                    item("~/Downloads/Printer.pkg", 800)
                ]),
                group(.appLeftovers, [item("~/Library/Application Support/org.example.oldapp", 830)]),
                group(.otherCaches, [
                    item("~/Library/Caches/Browser", 1300),
                    item("~/Library/Caches/cloud-drive", 540)
                ]),
                group(.largeFiles, [
                    item("~/Movies/Summer.mov", 28000),
                    item("~/Documents/Backup.zip", 13000)
                ])
            ]
        }

        private static func item(_ path: String, _ megabytes: UInt64, label: String? = nil) throws -> CleanupItem {
            try CleanupItem(
                path: path,
                label: label,
                sizeBytes: megabytes * 1_000_000,
                isSizePartial: path.contains("CoreSimulator"),
                changedAtSeconds: 1_760_000_000,
                fingerprint: megabytes
            )
        }

        private static func group(
            _ kind: CleanupGroupKind,
            _ items: [CleanupItem],
            skipped: [CareSkippedEntry] = []
        ) throws -> CleanupGroup {
            try CleanupGroup(kind: kind, content: .found(CleanupFindings(items: items, skipped: skipped)))
        }

        private static func result(isPartial: Bool) throws -> CleanupResult {
            let kept = try [
                CareSkippedEntry(path: "~/Library/Caches/org.example.reader", reason: .runningApp),
                CareSkippedEntry(path: "~/Library/Logs/Editor", reason: .permissionDenied)
            ]
            return try CleanupResult(
                previewID: UUID(),
                end: isPartial ? .stoppedByPerson : .finished,
                groups: [
                    CleanupGroupResult(
                        kind: .cachesAndLogs,
                        removedCount: isPartial ? 1 : 3,
                        removedBytes: isPartial ? 2_900_000_000 : 4_210_000_000,
                        kept: isPartial ? kept : []
                    ),
                    CleanupGroupResult(kind: .buildData, removedCount: 2, removedBytes: 6_900_000_000),
                    CleanupGroupResult(kind: .oldInstallers, removedCount: 2, removedBytes: 3_200_000_000)
                ],
                diskBefore: disk(212),
                diskAfter: disk(isPartial ? 214 : 223)
            )
        }
    }
#endif
