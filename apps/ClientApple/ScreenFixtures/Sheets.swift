#if DEBUG
    import CoreProtocol
    import SwiftUI
    import TransportCore

    enum SheetFixture: View {
        case pairMac
        case pairMacManual
        case tailnetSignIn
        case displayFocus
        case inputCheck
        case gestureGuide
        case gestureList
        case toolbarEditor
        case deviceGroups
        case cloudflareAccess
        case privacyLock
        case failoverBanner

        var body: some View {
            SheetFixtureScreen(fixture: self)
        }
    }

    private struct SheetFixtureScreen: View {
        private static let displays = [
            DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2),
            DisplayDescriptor(id: 2, name: "Built-in Display", width: 1512, height: 982, scaleFactor: 2),
            DisplayDescriptor(id: 3, name: "Display 3", width: 960, height: 514, scaleFactor: 2)
        ]

        let fixture: SheetFixture
        private let hostStore: PairedHostStore
        @State private var store: WorkspaceStore

        init(fixture: SheetFixture) {
            self.fixture = fixture
            let backend = InMemoryClientKeychainBackend()
            hostStore = PairedHostStore(backend: backend)
            _store = State(initialValue: Self.makeStore(for: fixture, backend: backend, hostStore: hostStore))
        }

        var body: some View {
            switch fixture {
            case .pairMac:
                PairingSheetView(store: store) { _ in }
            case .pairMacManual:
                PairingSheetView(store: store, startPage: .manual) { _ in }
            case .tailnetSignIn:
                TailnetSignInSheetView(store: store, hasStarted: true)
            case .displayFocus:
                DisplayFocusSheetView(store: store, displays: Self.displays)
            case .inputCheck:
                InputCheckSheetView(store: store)
            case .gestureGuide:
                GestureGuideSheetView(mode: .firstRunGuide) {}
            case .gestureList:
                GestureGuideSheetView(mode: .gestureList) {}
            case .toolbarEditor:
                ToolbarEditorSheetView(store: store) {}
            case .deviceGroups:
                DeviceGroupManagerSheetView(store: store)
                    .task {
                        await saveGroupedHosts()
                    }
            case .cloudflareAccess:
                CloudflareAuthSheetView(store: store, hostname: "mac.example.com") {}
            case .privacyLock:
                PrivacyLockOverlayView(store: store)
            case .failoverBanner:
                WorkspaceRootView(store: store)
            }
        }

        private func saveGroupedHosts() async {
            let hosts = [
                ("Studio Mac", "home"),
                ("MacBook Air", "home"),
                ("Office Mac", "work")
            ]
            for (index, host) in hosts.enumerated() {
                _ = try? await hostStore.saveHost(PairedHostRecord(
                    hostName: host.0,
                    publicKeyHex: String(repeating: "\(index + 1)", count: 64),
                    endpoints: ["192.168.1.\(20 + index):47800"],
                    pairedAtUnixSeconds: 1_796_558_400,
                    lastConnectedAtUnixSeconds: nil,
                    groupID: host.1
                ))
            }
            await store.loadPairedHosts()
        }

        private static func makeStore(
            for fixture: SheetFixture,
            backend: InMemoryClientKeychainBackend,
            hostStore: PairedHostStore
        ) -> WorkspaceStore {
            let preferences = InMemoryClientPreferenceBackend()
            preferences.set(fixture == .privacyLock, forKey: FaceIDLockController.preferenceKey)
            let lock = FaceIDLockController(
                authPort: FixedBiometryFixturePort(biometry: .faceID),
                preferences: preferences
            )
            if fixture == .privacyLock {
                lock.handleSceneWillDeactivateOrBackground(isBackground: true)
            }
            let store = WorkspaceStore(
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: lock,
                enableBonjour: false,
                networkPathMonitor: nil
            )
            switch fixture {
            case .tailnetSignIn:
                connect(store)
                if let signInURL = URL(string: "https://login.tailscale.com/a/1a2b3c4d5e") {
                    store.tailnetNodeState = .awaitingLogin(signInURL, reason: .notSignedIn)
                }
            case .displayFocus:
                connect(store)
                showVetroDisplay(in: store)
                store.displayFocusState.availableWindows = windows
            case .deviceGroups:
                store.deviceGroups = [
                    DeviceGroup(id: "home", name: "Home", createdAtUnixSeconds: 1_796_558_400),
                    DeviceGroup(id: "work", name: "Work", createdAtUnixSeconds: 1_796_558_400),
                    DeviceGroup(id: "servers", name: "Servers", createdAtUnixSeconds: 1_796_558_400)
                ]
            case .failoverBanner:
                connect(store)
                store.failoverStatus = .reconnecting(
                    hostName: "Studio Mac",
                    activeRoute: .localNetwork(host: "192.168.1.24", port: 47800),
                    cycle: 2,
                    maxCycles: 5
                )
            case .toolbarEditor:
                store.setToolbarHoldAction(.systemAction(.spotlight), forKeyID: "esc")
                store.setToolbarHoldAction(.shortcut(.copy), forKeyID: "system-\(SystemAction.missionControl.rawValue)")
            case .pairMac, .pairMacManual, .inputCheck, .gestureGuide, .gestureList, .cloudflareAccess, .privacyLock:
                break
            }
            return store
        }

        private static func connect(_ store: WorkspaceStore) {
            store.connectionState = .connected(hostName: "Studio Mac", displays: displays, hostInputEnabled: true)
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
        }

        private static func showVetroDisplay(in store: WorkspaceStore) {
            guard let info = try? DisplaySurfaceInfo(
                      displayID: 3, isVirtual: true, aspect: .viewport, width: 960, height: 514, scaleFactor: 2
                  ),
                  let outcome = try? SurfaceOutcome(requestID: nil, surfaceRevision: 1, surface: .display(info))
            else {
                return
            }
            store.activeDisplayID = info.displayID
            store.deviceDisplay.vetroDisplayID = info.displayID
            store.displayFocusState.activeOutcome = outcome
        }

        private static var windows: [WindowDescriptor] {
            [
                (UInt32(11), "Shopping List", "Notes"),
                (UInt32(12), "Inbox", "Mail"),
                (UInt32(13), "Downloads", "Finder")
            ].compactMap { window in
                guard let identity = try? WindowIdentity(windowID: window.0, ownerPID: 400, catalogRevision: 1) else {
                    return nil
                }
                return try? WindowDescriptor(
                    identity: identity,
                    title: window.1,
                    applicationName: window.2,
                    bundleID: nil,
                    availability: .visible
                )
            }
        }
    }
#endif
