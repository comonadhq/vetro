#if DEBUG
    import NetworkAdapters
    import SwiftUI
    import TransportCore

    enum MacDetailsFixture: View {
        case signedOut
        case asleep
        case away

        var body: some View {
            MadeOnce { MacDetailsFixtureScreen(fixture: self) }
        }
    }

    private struct MacDetailsFixtureScreen: View {
        private static let fixtureNow: Int64 = 1_796_620_000

        private let hostStore: PairedHostStore
        private let primaryHost: PairedHostRecord
        @State private var store: WorkspaceStore

        init(fixture: MacDetailsFixture) {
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
            let store = Self.makeStore(for: fixture, backend: backend, hostStore: hostStore)
            store.deviceGroups = [
                DeviceGroup(id: "home", name: "Home", createdAtUnixSeconds: 1_796_558_400),
                DeviceGroup(id: "work", name: "Work", createdAtUnixSeconds: 1_796_558_400)
            ]
            switch fixture {
            case .signedOut:
                break
            case .asleep:
                store.firstScreen.facts[primaryHost.publicKeyHex] = MacFact(
                    condition: .asleep,
                    atUnixSeconds: Self.fixtureNow
                )
            case .away:
                store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)
            }
            store.firstScreen.now = Self.fixtureNow
            _store = State(initialValue: store)
        }

        var body: some View {
            MacDetailsSheetView(store: store, host: primaryHost)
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

        private static func makeStore(
            for fixture: MacDetailsFixture,
            backend: InMemoryClientKeychainBackend,
            hostStore: PairedHostStore
        ) -> WorkspaceStore {
            let isAway = fixture == .away
            let now = fixtureNow
            return WorkspaceStore(
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                cloudflareAuthStore: CloudflareAuthStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                clock: { now },
                connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                    guard isAway else {
                        return 8
                    }
                    guard host == "127.0.0.1" else {
                        throw .requestTimedOut
                    }
                    return 64
                },
                dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                    throw .cloudflareAccessUnauthorized("signed out")
                },
                tailnetDialEndpoint: { _ in
                    isAway ? QuicDialEndpoint(host: "127.0.0.1", port: 47800) : nil
                },
                networkPathMonitor: nil
            )
        }
    }
#endif
