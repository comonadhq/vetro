#if DEBUG
    import CoreProtocol
    import NetworkAdapters
    import SwiftUI
    import TransportCore

    enum SettingsFixture: View {
        case root
        case deviceGroups
        case alerts
        case alertsOn
        case help
        case start
        case startScreen
        case keyboardTrackpad
        case privacy
        case privacyCustom
        case plan
        case diagnostics
        case about
        case notices

        var body: some View {
            MadeOnce { SettingsFixtureScreen(fixture: self) }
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
                initialDestination: destination,
                initialShowingThirdPartyNotices: fixture == .notices,
                aboutContent: AboutSettingsContent(version: "1.0", build: "28")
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
            case .root: nil
            case .deviceGroups: .deviceGroups
            case .alerts, .alertsOn: .alerts
            case .help: .help
            case .start: .start
            case .startScreen: .startScreen
            case .keyboardTrackpad: .keyboardTrackpad
            case .privacy, .privacyCustom: .privacy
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
                    lastConnectedAtUnixSeconds: 1_796_620_000,
                    groupID: ["home", "work"][index]
                ))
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
            if fixture == .privacyCustom {
                lockController.saveLockEnabled(true)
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
            store.entitlementSnapshot = ClientEntitlementSnapshot(
                mode: mode,
                plan: .none,
                hasPendingPurchase: false,
                readNumber: 1
            )
            store.deviceGroups = [("home", "Home"), ("work", "Work"), ("servers", "Servers")].map {
                DeviceGroup(id: $0.0, name: $0.1, createdAtUnixSeconds: 1_796_558_400)
            }
            store.alerts = ClientAlerts(receiver: FixtureAlertReceiver(), preferences: preferences)
            if fixture == .alertsOn {
                store.alerts.turn(true)
            }
            if fixture == .privacyCustom {
                store.privacy.cover = .plain
            }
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

    struct FixtureAlertReceiver: ApprovalAlertReceiving {
        let route = AlertRoute.ready

        func turnOn(addresses _: [Data]) async -> AlertPermission {
            .allowed
        }

        func turnOff() async {}
    }

    struct FixedBiometryFixturePort: BiometricAuthPort {
        let biometry: LAContextBiometryType
        var outcome = BiometricAuthOutcome.authenticated

        func biometryType() -> LAContextBiometryType {
            biometry
        }

        func canEvaluateBiometrics() -> Bool {
            biometry != .none
        }

        func authenticate(reason _: String) async -> BiometricAuthOutcome {
            outcome
        }
    }
#endif
