#if DEBUG
    import CoreProtocol
    import SwiftUI
    import TransportCore

    enum WorkspaceFixture: View {
        case trackpad
        case keyboard
        case mediaKeys
        case functionKeys
        case fullScreen
        case fullScreenTrackpad
        case tabletop
        case surfaceNotice

        var body: some View {
            WorkspaceFixtureScreen(fixture: self)
        }

        fileprivate var inputMode: WorkspaceInputSurfaceMode {
            switch self {
            case .trackpad, .surfaceNotice, .fullScreenTrackpad: .trackpad
            case .keyboard, .mediaKeys, .functionKeys, .fullScreen, .tabletop: .macKeyboard
            }
        }

        fileprivate var functionRow: MacKeyboardView.FunctionRow {
            switch self {
            case .mediaKeys: .mediaControls
            case .functionKeys: .functionKeys
            case .trackpad, .keyboard, .fullScreen, .fullScreenTrackpad, .tabletop, .surfaceNotice: .systemActions
            }
        }
    }

    private struct WorkspaceFixtureScreen: View {
        let fixture: WorkspaceFixture
        @State private var store: WorkspaceStore

        init(fixture: WorkspaceFixture) {
            self.fixture = fixture
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            GeometryReader { proxy in
                WorkspaceRootView(
                    store: store,
                    foldObservationOverride: foldObservation(in: proxy.size),
                    deckVisibilityOverride: (fixture == .fullScreen || fixture == .fullScreenTrackpad) ? .hidden : nil
                )
            }
            .environment(\.trackpadPreviewTouch, fixture == .trackpad ? UnitPoint(x: 0.62, y: 0.44) : nil)
            .defaultAppStorage(keyboardDefaults)
        }

        private var keyboardDefaults: UserDefaults {
            let defaults = UserDefaults(suiteName: "vetro.gallery.workspace.\(fixture.functionRow.rawValue)") ??
                .standard
            defaults.set(fixture.functionRow.rawValue, forKey: MacKeyboardView.functionRowStorageKey)
            return defaults
        }

        private func foldObservation(in size: CGSize) -> FoldObservation? {
            guard fixture == .tabletop else {
                return nil
            }
            let crease = CGRect(x: 0, y: floor(size.height * 0.5) - 12, width: size.width, height: 24)
            return FoldObservation(
                hingePosture: .partiallyOpen,
                hingeAngleDegrees: 110,
                divisionRegion: FoldDivisionRegion(frame: crease, isActive: true)
            )
        }

        private static func makeStore(for fixture: WorkspaceFixture) -> WorkspaceStore {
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
            store.inputMode = fixture.inputMode
            if fixture == .fullScreenTrackpad {
                store.setFullScreenTrackpadMode(true)
            }
            if fixture == .surfaceNotice {
                store.displayFocusState.surfaceNoticeBanner = "Display state sync timed out."
            }
            return store
        }
    }
#endif
