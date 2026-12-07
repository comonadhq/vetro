#if DEBUG
    import CoreProtocol
    import SwiftUI
    import TransportCore

    enum IPadWorkspaceFixture: View {
        case hardwareKeyboard

        var body: some View {
            IPadWorkspaceFixtureScreen()
        }
    }

    private struct IPadWorkspaceFixtureScreen: View {
        @State private var store: WorkspaceStore

        init() {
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
            let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
            store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            _store = State(initialValue: store)
        }

        var body: some View {
            WorkspaceRootView(store: store, hardwareInputOverride: true)
        }
    }
#endif
