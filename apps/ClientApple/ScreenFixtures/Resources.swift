#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum ResourcesFixture: View {
        case macResources

        var body: some View {
            MadeOnce { ResourcesFixtureScreen() }
        }
    }

    private struct ResourcesFixtureScreen: View {
        @State private var store: WorkspaceStore

        init() {
            let store = CareFixtureStore.make()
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
            store.productivity.openApps.rows = Self.openApps
            _store = State(initialValue: store)
        }

        var body: some View {
            ResourceSheetView(store: store, hostName: "Studio Mac") {}
        }

        private static var openApps: [ClientOpenAppsState.Row] {
            [
                row(1, "Code Editor", megabytes: 4800, .open),
                row(2, "Browser", megabytes: 2100, .closing),
                row(3, "Letters", megabytes: 640, .stillOpen),
                row(4, "Music", megabytes: 420, .closed),
                row(5, "Finder", megabytes: 310, .open)
            ]
            .compactMap(\.self)
        }

        private static func row(
            _ id: Int32,
            _ name: String,
            megabytes: UInt64,
            _ state: ClientOpenAppsState.RowState
        ) -> ClientOpenAppsState.Row? {
            let app = try? OpenApp(
                processID: id,
                name: name,
                bundleID: nil,
                memoryBytes: megabytes * 1_048_576,
                canQuit: name != "Finder"
            )
            return app.map { ClientOpenAppsState.Row(app: $0, state: state) }
        }
    }
#endif
