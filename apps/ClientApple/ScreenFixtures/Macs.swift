#if DEBUG
    import SwiftUI
    import TransportCore

    enum MacsFixture: View {
        case list
        case details

        var body: some View {
            MacsFixtureScreen(fixture: self)
        }
    }

    private struct MacsFixtureScreen: View {
        let fixture: MacsFixture
        private let hostStore: PairedHostStore
        private let primaryHost: PairedHostRecord
        @State private var store: WorkspaceStore

        init(fixture: MacsFixture) {
            self.fixture = fixture
            let backend = InMemoryClientKeychainBackend()
            hostStore = PairedHostStore(backend: backend)
            primaryHost = PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: String(repeating: "1", count: 64),
                endpoints: [
                    "lan://192.168.1.24:47800",
                    "ts://studio-vetro.tail1a2b3.ts.net",
                    "cf://studio.example.com"
                ],
                pairedAtUnixSeconds: 1_796_558_400,
                lastConnectedAtUnixSeconds: 1_796_620_000,
                groupID: "home"
            )
            let store = WorkspaceStore(
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            store.deviceGroups = [
                DeviceGroup(id: "home", name: "Home", createdAtUnixSeconds: 1_796_558_400),
                DeviceGroup(id: "work", name: "Work", createdAtUnixSeconds: 1_796_558_400)
            ]
            _store = State(initialValue: store)
        }

        var body: some View {
            Group {
                switch fixture {
                case .list:
                    SettingsSheetView(store: store, initialDestination: .macs)
                case .details:
                    MacDetailsSheetView(store: store, host: primaryHost)
                }
            }
            .task {
                await seedHosts()
            }
        }

        private func seedHosts() async {
            let laptop = PairedHostRecord(
                hostName: "MacBook Pro",
                publicKeyHex: String(repeating: "2", count: 64),
                endpoints: [
                    "lan://192.168.1.31:47800",
                    "ts://macbook-vetro.tail1a2b3.ts.net"
                ],
                pairedAtUnixSeconds: 1_796_558_500,
                lastConnectedAtUnixSeconds: 1_796_621_000,
                groupID: "work"
            )
            _ = try? await hostStore.saveHost(primaryHost)
            _ = try? await hostStore.saveHost(laptop)
            await store.loadPairedHosts()
        }
    }
#endif
