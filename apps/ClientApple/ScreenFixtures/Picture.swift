#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum PictureFixture: View {
        case fullDisplayKeyboard
        case zoomed
        case zoomedTrackpad
        case trackpadWord

        var body: some View {
            MadeOnce { PictureFixtureScreen(fixture: self) }
        }
    }

    private struct PictureFixtureScreen: View {
        @State private var store: WorkspaceStore

        init(fixture: PictureFixture) {
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            WorkspaceRootView(store: store)
        }

        private static func makeStore(for fixture: PictureFixture) -> WorkspaceStore {
            let store = WorkspaceStore(
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil,
                productivityConfig: ClientProductivityConfiguration(menuAnswerLimit: .seconds(3600))
            )
            store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            store.screenState.isLeftHanded = ProcessInfo.processInfo.arguments.contains("--vetro-ui-test-left-handed")
            store.applyScreenSetup(setup(for: fixture))
            FixturePicture.present(
                on: store.videoRenderer,
                size: fixture == .fullDisplayKeyboard
                    ? CGSize(width: 1608, height: 3000) : CGSize(width: 2560, height: 1600),
                scene: .windows
            )
            show(fixture, in: store)
            return store
        }

        private static func setup(for fixture: PictureFixture) -> ScreenSetup {
            switch fixture {
            case .fullDisplayKeyboard: ScreenSetup(model: .pointer, view: .full, isKeyboardShown: true)
            case .zoomed: ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)
            case .zoomedTrackpad: ScreenSetup(model: .pointer, view: .split, isKeyboardShown: false)
            case .trackpadWord: ScreenSetup(model: .touch, view: .split, isKeyboardShown: false)
            }
        }

        private static func show(_ fixture: PictureFixture, in store: WorkspaceStore) {
            switch fixture {
            case .fullDisplayKeyboard: break
            case .zoomed, .zoomedTrackpad: store.setZoomScale(2, centeredAt: CGPoint(x: 0.3, y: 0.3))
            case .trackpadWord: store.touchAndToolbar.namesTrackpad = true
            }
        }
    }
#endif
