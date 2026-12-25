#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum ResourcesFixture: View {
        case macResources

        var body: some View {
            ResourcesFixtureScreen()
        }
    }

    private struct ResourcesFixtureScreen: View {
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
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: [DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)],
                hostInputEnabled: true
            )
            if let snapshot = try? HostResourceSnapshot(
                cpuUsagePermille: 345,
                memoryUsedBytes: 12_884_901_888,
                memoryAvailableBytes: 21_474_836_480,
                memoryTotalBytes: 34_359_738_368,
                diskAvailableBytes: 268_435_456_000,
                diskTotalBytes: 1_073_741_824_000,
                uptimeSeconds: 188_100,
                battery: HostBatteryState(percent: 84, isCharging: true)
            ) {
                store.productivity.latestResourceSnapshot = snapshot
            }
            _store = State(initialValue: store)
        }

        var body: some View {
            ResourceSheetView(store: store, hostName: "Studio Mac") {}
        }
    }
#endif
