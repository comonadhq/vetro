#if DEBUG && VETRO_WORD_LINE
    import CoreProtocol
    import NetworkAdapters
    import SwiftUI
    import TransportCore

    struct LendMicrophoneFixture: View {
        enum Step {
            case hint, words, askIsOff, needsAHand, locked, refused
        }

        private static let mac = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "1", count: 64),
            endpoints: ["lan://192.168.1.24:47800"],
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: 1_796_620_000
        )

        @State private var store: WorkspaceStore

        init(step: Step) {
            let backend = InMemoryClientKeychainBackend()
            let store = WorkspaceStore(
                hostStore: PairedHostStore(backend: backend),
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil,
                productivityConfig: ClientProductivityConfiguration(dictationBackend: FixtureSpeech(step: step))
            )
            store.lentMicrophone.openEar = FixtureEar(step: step)
            store.lentMicrophone.openLine = { _, _ in .open(FixtureWordLine.line(step)) }
            _store = State(initialValue: store)
        }

        var body: some View {
            MicrophonePageView(store: store, host: Self.mac)
        }
    }

    private struct FixtureSpeech: OnDeviceDictationBackend {
        let step: LendMicrophoneFixture.Step
        let isMicrophoneUndecided = false

        func requestMicrophonePermission() async -> DictationPermissionStatus {
            step == .refused ? .microphoneDenied : .granted
        }

        func startSession(
            locale _: Locale,
            isStillAuthorized _: @escaping @MainActor @Sendable () -> Bool
        ) async throws(DictationBackendError) -> any DictationTranscribingSession {
            throw .cancelled
        }

        func catalog() async -> DictationCatalog {
            DictationCatalog(supported: ["en-GB"], installed: ["en-GB"], phoneLanguage: "en-GB")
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

    private enum FixtureWordLine {
        static func line(_ step: LendMicrophoneFixture.Step) -> WordLine<PhoneWords, MacEar> {
            let (messages, input) = AsyncStream<MacEar>.makeStream()
            if let message = message(step) { input.yield(message) }
            return WordLine(
                next: {
                    for await message in messages { return message }
                    return nil
                },
                send: { _ in },
                close: { _ in input.finish() }
            )
        }

        private static func message(_ step: LendMicrophoneFixture.Step) -> MacEar? {
            let show: MacEar.Show? = switch step {
            case .hint, .words, .refused: .listening
            case .askIsOff: .askIsOff
            case .needsAHand: .lookAtMac
            case .locked: nil
            }
            guard let show else {
                return .ended(.locked)
            }
            return (try? MacEar.State(language: "en-GB", sentence: 1, show: show)).map(MacEar.state)
        }
    }

    private struct FixtureEar: EarOpening, OpenEar {
        let events: AsyncStream<EarEvent>

        init(step: LendMicrophoneFixture.Step) {
            let (events, input) = AsyncStream<EarEvent>.makeStream()
            self.events = events
            if step == .words, let words = try? HeardWords(
                sentence: 1,
                text: "Open Notes and write the list for the weekend",
                isFinal: false
            ) {
                input.yield(.words(words))
            }
        }

        func open(
            _: String,
            isStillAuthorized _: @escaping @MainActor @Sendable () -> Bool
        ) async throws(DictationBackendError) -> any OpenEar {
            self
        }

        func cut(to _: UInt32) async {}
        func drop(to _: UInt32) async {}
        func finish() async {}
        func close() async {}
    }
#endif
