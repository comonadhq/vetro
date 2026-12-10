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
        private let hostStore: PairedHostStore
        private let studioHost: PairedHostRecord
        private let isReadOnlyUITest: Bool
        @State private var store: WorkspaceStore

        init(fixture: WorkspaceFixture) {
            self.fixture = fixture
            let readOnly = ProcessInfo.processInfo.arguments.contains("--vetro-ui-test-read-only")
            isReadOnlyUITest = readOnly
            let backend = InMemoryClientKeychainBackend()
            let hostStore = PairedHostStore(backend: backend)
            self.hostStore = hostStore
            studioHost = PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: String(repeating: "a", count: 64),
                endpoints: ["192.168.1.24:47800"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: 2000
            )
            let initialStore = Self.makeStore(
                for: fixture,
                backend: backend,
                hostStore: hostStore,
                host: studioHost,
                isReadOnlyUITest: readOnly
            )
            _store = State(initialValue: initialStore)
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
            .task {
                if isReadOnlyUITest {
                    let primaryHost = PairedHostRecord(
                        hostName: "Office Mac",
                        publicKeyHex: String(repeating: "b", count: 64),
                        endpoints: ["192.168.1.25:47800"],
                        pairedAtUnixSeconds: 500,
                        lastConnectedAtUnixSeconds: 1500
                    )
                    _ = try? await hostStore.saveHost(primaryHost)
                }
                _ = try? await hostStore.saveHost(studioHost)
                await store.loadPairedHosts()
            }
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

        private static func makeStore(
            for fixture: WorkspaceFixture,
            backend: InMemoryClientKeychainBackend,
            hostStore: PairedHostStore,
            host: PairedHostRecord,
            isReadOnlyUITest: Bool
        ) -> WorkspaceStore {
            let store = WorkspaceStore(
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(
                    entitlementMode: isReadOnlyUITest ? .storeKitManaged : .selfBuilt
                ),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            store.activeConnectedHostPublicKeyHex = host.publicKeyHex
            let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
            store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            if isReadOnlyUITest {
                store.activeHostAccessLevel = .readOnlyDueToTierLimit
            }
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
