#if DEBUG
    import CoreProtocol
    import SwiftUI
    import TransportCore

    enum WorkspaceFixture: View {
        case split
        case splitTrackpad
        case functionKeys
        case spaceClick
        case fullTouch
        case fullPointer
        case fullKeyboard
        case fan
        case macPanel
        case tabletop
        case surfaceNotice
        case blocked

        var body: some View {
            WorkspaceFixtureScreen(fixture: self)
        }

        fileprivate var previewTouch: UnitPoint? {
            self == .splitTrackpad || self == .spaceClick ? UnitPoint(x: 0.62, y: 0.44) : nil
        }

        fileprivate var setup: ScreenSetup {
            switch self {
            case .split, .functionKeys, .spaceClick, .tabletop, .surfaceNotice, .blocked, .fan, .macPanel:
                ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)
            case .splitTrackpad: ScreenSetup(model: .pointer, view: .split, isKeyboardShown: false)
            case .fullTouch: ScreenSetup(model: .touch, view: .full, isKeyboardShown: false)
            case .fullPointer: ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false)
            case .fullKeyboard: ScreenSetup(model: .pointer, view: .full, isKeyboardShown: true)
            }
        }
    }

    private struct WorkspaceFixtureFlags {
        let isReadOnly: Bool
        let isViewOnly: Bool
        let showShortcutBar: Bool
        let showsUnlabeledButtonControl: Bool

        init(arguments: [String]) {
            isReadOnly = arguments.contains("--vetro-ui-test-read-only")
            isViewOnly = arguments.contains("--vetro-ui-test-view-only")
            showShortcutBar = arguments.contains("--vetro-ui-test-shortcut-bar")
            showsUnlabeledButtonControl = arguments.contains("--vetro-ui-test-unlabeled-button")
        }
    }

    private struct WorkspaceFixtureScreen: View {
        let fixture: WorkspaceFixture
        private let hostStore: PairedHostStore
        private let studioHost: PairedHostRecord
        private let flags: WorkspaceFixtureFlags
        @State private var store: WorkspaceStore

        init(fixture: WorkspaceFixture) {
            self.fixture = fixture
            let flags = WorkspaceFixtureFlags(arguments: ProcessInfo.processInfo.arguments)
            self.flags = flags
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
                flags: flags
            )
            _store = State(initialValue: initialStore)
        }

        var body: some View {
            GeometryReader { proxy in
                WorkspaceRootView(
                    store: store,
                    foldObservationOverride: foldObservation(in: proxy.size),
                    observesHardwareInput: false,
                    isToolFanOpen: fixture == .fan,
                    isMacPanelPresented: fixture == .macPanel
                )
            }
            .overlay(alignment: .bottomTrailing) {
                if flags.showsUnlabeledButtonControl {
                    Button(
                        action: {},
                        label: {
                            Color.clear
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                    )
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("vetro.uiTest.unlabeledButton")
                    .padding(16)
                }
            }
            .environment(\.trackpadPreviewTouch, fixture.previewTouch)
            .environment(\.keyboardPreviewLayer, fixture == .functionKeys ? .function : nil)
            .task {
                if flags.isReadOnly {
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

        private static func movePointer(in store: WorkspaceStore) {
            let points = [CGPoint(x: 100, y: 100), CGPoint(x: 160, y: 90)]
            let samples = points.map { [TrackpadTouchSample(id: 1, location: $0)] }
            _ = store.trackpadEngine.touchesBegan(samples[0], at: 0, cursor: &store.cursorState)
            _ = store.trackpadEngine.touchesMoved(
                samples[1],
                at: 0.1,
                surface: PointerSurface(
                    bounds: CGRect(x: 0, y: 0, width: 402, height: 201),
                    pictureSize: store.shownPictureSize
                ),
                cursor: &store.cursorState
            )
        }

        private static func makeStore(
            for fixture: WorkspaceFixture,
            backend: InMemoryClientKeychainBackend,
            hostStore: PairedHostStore,
            host: PairedHostRecord,
            flags: WorkspaceFixtureFlags
        ) -> WorkspaceStore {
            let store = WorkspaceStore(
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(
                    entitlementMode: flags.isReadOnly ? .storeKitManaged : .selfBuilt
                ),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            store.activeConnectedHostPublicKeyHex = host.publicKeyHex
            let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: [display],
                hostInputEnabled: !flags.isViewOnly
            )
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            if flags.isReadOnly {
                store.activeHostAccessLevel = .readOnlyDueToTierLimit
            }
            if flags.showShortcutBar {
                store.setShortcutBarVisible(true)
            }
            store.applyScreenSetup(fixture.setup)
            if fixture == .spaceClick {
                movePointer(in: store)
            }
            if fixture == .blocked {
                store.handleIncomingInputBlock(.passwordField)
            }
            FixturePicture.present(on: store.videoRenderer, size: CGSize(width: 2560, height: 1600))
            if fixture == .surfaceNotice {
                store.displayFocusState.surfaceNoticeBanner = "Display state sync timed out."
            }
            return store
        }
    }
#endif
