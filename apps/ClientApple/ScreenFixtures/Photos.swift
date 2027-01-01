#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum PhotosFixture: View {
        case sending
        case finished
        case largeImage

        var body: some View {
            MadeOnce { PhotosFixtureScreen(fixture: self) }
        }
    }

    private struct PhotosFixtureScreen: View {
        let fixture: PhotosFixture
        @State private var store: WorkspaceStore

        init(fixture: PhotosFixture) {
            self.fixture = fixture
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            switch fixture {
            case .sending, .finished: PhotoTransferSheetView(store: store)
            case .largeImage: WorkspaceRootView(store: store)
            }
        }

        private static func makeStore(for fixture: PhotosFixture) -> WorkspaceStore {
            let store = WorkspaceStore(
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            switch fixture {
            case .sending:
                let video = ClientPhotoQueue.Sending(
                    sentBytes: 760_000_000,
                    totalBytes: 1_900_000_000,
                    speed: .measured(bytesPerSecond: 6_500_000)
                )
                show([.saved, .sending(video), .loading(0.25), .waiting], in: store)
            case .finished:
                let fullMac = UnsentFileReason.macNeedsSpace(missingBytes: 3_200_000_000)
                show([.saved, .failed(.tooLarge), .notLoaded, .unsent(fullMac)], in: store)
            case .largeImage:
                store.productivity.clipboardPushStatus = .imageTooLarge(store.clipboardFolder)
            }
            return store
        }

        private static func show(_ states: [ClientPhotoQueue.State], in store: WorkspaceStore) {
            let rows = store.productivity.photos.start(
                ["IMG_0412.HEIC", "IMG_0415.MOV", "IMG_0416", "IMG_0419"],
                for: store.activeConnectedHostPublicKeyHex
            )
            for (row, state) in zip(rows, states) {
                store.productivity.photos.change(row, to: state)
            }
        }
    }
#endif
