#if DEBUG
    import CoreProtocol
    import SwiftUI

    struct AskComposeFixture: View {
        enum Step {
            case rest
            case listening
            case missingFile
            case download
            case refused
        }

        let step: Step
        @State private var store: WorkspaceStore
        @State private var asked: String?

        init(step: Step) {
            self.step = step
            _store = State(initialValue: Self.makeStore(step: step))
        }

        var body: some View {
            AskComposer(store: store, onBack: {}, start: { words, _ in asked = words }, targetApp: "Calendar")
                .overlay(alignment: .bottom) {
                    if let asked {
                        Text(verbatim: asked).accessibilityIdentifier("fixture.asked")
                    }
                }
                .task {
                    if step != .rest {
                        store.voiceRemote.touch(.tap, on: store)
                    }
                }
        }

        private static func makeStore(step: Step) -> WorkspaceStore {
            let store = ApprovalFixture.makeConnectedStore(
                productivityConfig: ClientProductivityConfiguration(dictationBackend: FixtureVoice(step: step))
            )
            store.sessionStateMachine = (try? FixtureSession.agreed()) ?? store.sessionStateMachine
            store.screenState.isAskOnMac = true
            store.productivity.dictationLanguages = DictationLanguages(["en-GB"])
            store.productivity.frontmostAppBundleID = try? FrontmostAppBundleID("com.apple.iCal")
            if step == .download {
                store.productivity.dictationDownload = .running("en-GB", percent: 40)
            }
            return store
        }
    }

    private struct FixtureVoice: OnDeviceDictationBackend {
        let step: AskComposeFixture.Step
        let isMicrophoneUndecided = false

        func requestMicrophonePermission() async -> DictationPermissionStatus {
            step == .refused ? .microphoneDenied : .granted
        }

        func startSession(
            locale _: Locale,
            isStillAuthorized _: @escaping @MainActor @Sendable () -> Bool
        ) async throws(DictationBackendError) -> any DictationTranscribingSession {
            switch step {
            case .rest, .listening: FixtureVoiceSession()
            case .missingFile, .download: throw .needsDownload("en-GB")
            case .refused: throw .permissionDenied
            }
        }

        func catalog() async -> DictationCatalog {
            DictationCatalog(supported: ["en-GB"], installed: [], phoneLanguage: "en-GB")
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

    private struct FixtureVoiceSession: DictationTranscribingSession {
        let events: AsyncStream<DictationStreamEvent>
        private let continuation: AsyncStream<DictationStreamEvent>.Continuation

        init() {
            (events, continuation) = AsyncStream.makeStream(of: DictationStreamEvent.self)
            continuation.yield(.finalized("Show next month"))
            continuation.yield(.volatile("then search for"))
        }

        func finishGracefully() async {
            continuation.yield(.finalized("then search for lunch"))
            continuation.finish()
        }

        func cancelImmediately() async {
            continuation.finish()
        }
    }
#endif
