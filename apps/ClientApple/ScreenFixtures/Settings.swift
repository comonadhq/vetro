#if DEBUG
    import CoreProtocol
    import SwiftUI
    import TransportCore

    enum SettingsFixture: View {
        case root
        case searchEmpty
        case cloudflare
        case general
        case keyboardTrackpad
        case security
        case plan
        case diagnostics
        case about
        case notices

        var body: some View {
            SettingsFixtureScreen(fixture: self)
        }
    }

    private struct SettingsFixtureScreen: View {
        let fixture: SettingsFixture
        private let hostStore: PairedHostStore
        @State private var store: WorkspaceStore

        init(fixture: SettingsFixture) {
            self.fixture = fixture
            let backend = InMemoryClientKeychainBackend()
            hostStore = PairedHostStore(backend: backend)
            _store = State(initialValue: Self.makeStore(for: fixture, backend: backend, hostStore: hostStore))
        }

        var body: some View {
            SettingsSheetView(
                store: store,
                initialQuery: fixture == .searchEmpty ? "zzz" : "",
                initialDestination: destination,
                initialShowingThirdPartyNotices: fixture == .notices,
                aboutContent: AboutSettingsContent(version: "1.0", build: "28", buildMode: "Client ready")
            )
            .defaultAppStorage(appearanceDefaults)
            .task {
                await seedPairedHosts()
            }
        }

        private var appearanceDefaults: UserDefaults {
            let defaults = UserDefaults(suiteName: "vetro.gallery.settings") ?? .standard
            defaults.set(ClientAppearancePreference.system.rawValue, forKey: ClientAppearancePreference.storageKey)
            return defaults
        }

        private var destination: SettingsDestination? {
            switch fixture {
            case .root, .searchEmpty: nil
            case .cloudflare: .cloudflare
            case .general: .general
            case .keyboardTrackpad: .keyboardTrackpad
            case .security: .security
            case .plan: .plan
            case .diagnostics: .diagnostics
            case .about, .notices: .about
            }
        }

        private func seedPairedHosts() async {
            let hosts = [
                (
                    "Studio Mac",
                    [
                        "lan://192.168.1.24:47800",
                        "ts://studio-vetro.tail1a2b3.ts.net",
                        "cf://studio-mac-vetro.example.com"
                    ]
                ),
                (
                    "MacBook Pro",
                    ["lan://192.168.1.31:47800", "ts://macbook-vetro.tail1a2b3.ts.net"]
                )
            ]
            for (index, item) in hosts.enumerated() {
                _ = try? await hostStore.saveHost(PairedHostRecord(
                    hostName: item.0,
                    publicKeyHex: String(repeating: "\(index + 1)", count: 64),
                    endpoints: item.1,
                    pairedAtUnixSeconds: 1_796_558_400,
                    lastConnectedAtUnixSeconds: 1_796_620_000
                ))
            }
            if fixture == .cloudflare {
                try? await store.saveCloudflareServiceToken(
                    clientID: "vetro-fixture-client-id",
                    clientSecret: "vetro-fixture-client-secret",
                    forHostname: "studio-mac-vetro.example.com"
                )
            }
            await store.loadPairedHosts()
        }

        private static func makeStore(
            for fixture: SettingsFixture,
            backend: InMemoryClientKeychainBackend,
            hostStore: PairedHostStore
        ) -> WorkspaceStore {
            let preferences = InMemoryClientPreferenceBackend()
            let lockController = FaceIDLockController(
                authPort: FixedBiometryFixturePort(biometry: .faceID),
                preferences: preferences
            )
            if fixture == .security || fixture == .root {
                lockController.enableLock()
            }
            let mode: EntitlementMode = fixture == .plan || fixture == .root ? .storeKitManaged : .selfBuilt
            let store = WorkspaceStore(
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                cloudflareAuthStore: CloudflareAuthStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: mode),
                faceIDLockController: lockController,
                enableBonjour: false,
                networkPathMonitor: nil
            )
            if fixture == .diagnostics {
                let display = DisplayDescriptor(
                    id: 1,
                    name: "Studio Display",
                    width: 2560,
                    height: 1440,
                    scaleFactor: 2
                )
                store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
                store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            }
            return store
        }
    }

    struct FixedBiometryFixturePort: BiometricAuthPort {
        let biometry: LAContextBiometryType

        func biometryType() -> LAContextBiometryType {
            biometry
        }

        func canEvaluateBiometrics() -> Bool {
            biometry != .none
        }

        func authenticate(reason _: String) async -> BiometricAuthOutcome {
            .authenticated
        }
    }
#endif
