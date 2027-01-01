#if DEBUG
    import CoreProtocol
    import Foundation
    import NetworkAdapters
    import SwiftUI

    struct MacSwitchFixture: View {
        enum Step {
            case choices
            case connecting
            case slow
        }

        let step: Step
        private let hostStore: PairedHostStore
        private let macs: [PairedHostRecord]
        @State private var store: WorkspaceStore

        init(step: Step) {
            self.step = step
            let backend = InMemoryClientKeychainBackend()
            hostStore = PairedHostStore(backend: backend)
            macs = zip(["Studio Mac", "MacBook Pro", "Server"], ["a", "b", "c"]).map { name, key in
                PairedHostRecord(
                    hostName: name,
                    publicKeyHex: String(repeating: key, count: 64),
                    endpoints: ["lan://192.168.1.24:47800"],
                    pairedAtUnixSeconds: 1000,
                    lastConnectedAtUnixSeconds: 2000
                )
            }
            _store = State(initialValue: Self.makeStore(step: step, backend: backend, hosts: hostStore, macs: macs))
        }

        var body: some View {
            Group {
                if step == .slow, let attempt = store.pendingConnectAttempt {
                    ConnectingView(store: store, attempt: attempt, helpTime: .zero)
                } else {
                    WorkspaceRootView(
                        store: store,
                        observesHardwareInput: false,
                        isMacPanelPresented: step == .choices
                    )
                }
            }
            .task {
                for mac in macs {
                    _ = try? await hostStore.saveHost(mac)
                }
                await store.loadPairedHosts()
            }
        }

        private static func makeStore(
            step: Step,
            backend: InMemoryClientKeychainBackend,
            hosts: PairedHostStore,
            macs: [PairedHostRecord]
        ) -> WorkspaceStore {
            let store = WorkspaceStore(
                hostStore: hosts,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            guard step == .choices else {
                store.productivity.returnMac = step == .slow ? nil : macs[0]
                store.pendingConnectAttempt = PendingConnectAttempt(
                    token: UUID(),
                    hostPublicKeyHex: macs[1].publicKeyHex,
                    hostName: macs[1].hostName,
                    macSeenAtUnixSeconds: nil,
                    way: .tailscale,
                    hasPlan: true
                )
                return store
            }
            store.activeConnectedHostPublicKeyHex = macs[0].publicKeyHex
            store.connectionState = .connected(
                hostName: macs[0].hostName,
                displays: [DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)],
                hostInputEnabled: true
            )
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            store.setDiscoveredHostsForTesting([DiscoveredLocalHost(
                serviceName: macs[1].hostName,
                domain: "local.",
                hostPublicKeyFingerprint: String(macs[1].publicKeyHex.prefix(16)),
                port: 47800,
                endpoint: .service(name: macs[1].hostName, type: "_vetro._udp", domain: "local.", interface: nil)
            )])
            FixturePicture.present(on: store.videoRenderer, size: CGSize(width: 2560, height: 1600))
            store.shownFunction = .switchMac
            return store
        }
    }
#endif
