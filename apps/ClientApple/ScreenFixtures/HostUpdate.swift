#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum HostUpdateFixture: View {
        case macUpdate

        var body: some View {
            MadeOnce { HostUpdateFixtureScreen() }
        }
    }

    private struct HostUpdateFixtureScreen: View {
        @State private var store: WorkspaceStore

        init() {
            let backend = InMemoryClientKeychainBackend()
            let store = WorkspaceStore(
                hostStore: PairedHostStore(backend: backend),
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
            let welcome = FailoverWelcomePayload(
                hostName: "Studio Mac",
                displays: [display],
                inputEnabled: true,
                features: .v1Baseline
            )
            if let negotiated = try? store.makeNegotiatedFailoverStateMachine(
                peerID: String(repeating: "a", count: 64),
                welcome: welcome
            ) {
                store.sessionStateMachine = negotiated
            }
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: [display],
                hostInputEnabled: true
            )
            if let current = try? HostUpdateVersionInfo(version: "1.0.0", build: "10000999"),
               let next = try? HostUpdateVersionInfo(version: "1.0.1", build: "10001000"),
               let available = try? HostUpdateAvailableInfo(
                   available: next,
                   releaseNotesSummary: "Signed reliability improvements and faster display reconnect."
               ),
               let payload = try? HostUpdateStatusPayload(current: current, state: .available(available)) {
                store.handleIncomingHostUpdateStatus(payload, token: store.activeSessionToken)
            }
            _store = State(initialValue: store)
        }

        var body: some View {
            HostUpdateSheetView(store: store, hostName: "Studio Mac") {}
        }
    }
#endif
