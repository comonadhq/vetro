#if DEBUG
    import CoreProtocol
    import SwiftUI

    struct DictationFixture: View {
        enum Step {
            case sheet
            case key
            case listening
            case question
            case download
        }

        let step: Step
        @State private var store: WorkspaceStore

        init(step: Step) {
            self.step = step
            _store = State(initialValue: Self.makeStore(step: step))
        }

        var body: some View {
            if step == .sheet {
                DictationLanguagesSheetView(store: store) {}
            } else {
                WorkspaceRootView(store: store, observesHardwareInput: false)
            }
        }

        private static func makeStore(step: Step) -> WorkspaceStore {
            let backend = InMemoryClientKeychainBackend()
            let store = WorkspaceStore(
                hostStore: PairedHostStore(backend: backend),
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil,
                productivityConfig: ClientProductivityConfiguration(dictationBackend: FixtureDictationBackend())
            )
            store.productivity.dictationLanguages = DictationLanguages(["en-GB", "de-DE"])
            guard step != .sheet else {
                return store
            }
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: [DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)],
                hostInputEnabled: true
            )
            FixturePicture.present(on: store.videoRenderer, size: CGSize(width: 2560, height: 1600))
            switch step {
            case .listening: store.productivity.dictationState = .listening(volatileText: "see you at nine")
            case .question: store.productivity.dictationDownload = .asking("de-DE")
            case .download: store.productivity.dictationDownload = .running("de-DE", percent: 40)
            case .sheet, .key: break
            }
            return store
        }
    }

    private struct FixtureDictationBackend: OnDeviceDictationBackend {
        let isMicrophoneUndecided = false

        func requestMicrophonePermission() async -> DictationPermissionStatus {
            .microphoneDenied
        }

        func startSession(
            locale _: Locale,
            isStillAuthorized _: @escaping @MainActor @Sendable () -> Bool
        ) async throws(DictationBackendError) -> any DictationTranscribingSession {
            throw .permissionDenied
        }

        func catalog() async -> DictationCatalog {
            DictationCatalog(
                supported: ["de-DE", "en-GB", "en-US", "es-ES", "fr-FR", "it-IT", "ja-JP", "ko-KR", "pt-BR", "zh-CN"],
                installed: ["en-GB", "en-US", "de-DE"],
                phoneLanguage: "en-GB"
            )
        }

        func download(
            _: String,
            keeping _: DictationLanguages,
            onProgress _: @escaping @MainActor @Sendable (Int) -> Void
        ) async throws(DictationBackendError) {
            throw .cancelled
        }

        func release(_: String) async {}
    }
#endif
