#if DEBUG
    import CoreProtocol
    import SwiftUI
    import TransportCore

    enum SheetFixture: View {
        case pairMac
        case pairMacFound
        case pairMacDigits
        case pairMacPaired
        case pairMacCameraOff
        case pairMacNoCamera
        case pairMacManual
        case tailnetSignIn
        case displayFocus
        case displayFocusOff
        case displayFocusTwo
        case displayFocusRefused
        case displayFocusViewOnly
        case displayFocusOldMac
        case displayFocusBlackScreens
        case gestureList
        case toolbarEditor
        case cloudflareAccess

        var body: some View {
            MadeOnce { SheetFixtureScreen(fixture: self) }
        }
    }

    private struct SheetFixtureScreen: View {
        private static let displays = [
            DisplayDescriptor(id: 1, name: "Display 1", width: 2560, height: 1440, scaleFactor: 2),
            DisplayDescriptor(id: 2, name: "Display 2", width: 1512, height: 982, scaleFactor: 2),
            DisplayDescriptor(id: 3, name: "Display 3", width: 960, height: 514, scaleFactor: 2)
        ]

        private static func displays(for fixture: SheetFixture) -> [DisplayDescriptor] {
            fixture == .displayFocusOff ? Array(displays.prefix(2)) : displays
        }

        private static let studio = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: ["lan://192.168.1.24:47800", "ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: 2000,
            signerLoginName: "alex@example.com"
        )

        let fixture: SheetFixture
        @State private var store: WorkspaceStore

        init(fixture: SheetFixture) {
            self.fixture = fixture
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            switch fixture {
            case .pairMac:
                PairingSheetView(store: store, camera: .ready) { _ in }
            case .pairMacFound, .pairMacDigits:
                PairingSheetView(
                    store: store, camera: .ready, attempt: PairingAttempt(foundMac: "Studio Mac")
                ) { _ in }
            case .pairMacPaired:
                PairingSheetView(
                    store: store, camera: .ready, attempt: PairingAttempt(foundMac: "Studio Mac", isPaired: true)
                ) { _ in }
            case .pairMacCameraOff:
                PairingSheetView(store: store, camera: .off) { _ in }
            case .pairMacNoCamera:
                PairingSheetView(store: store, camera: .missing) { _ in }
            case .pairMacManual:
                PairingSheetView(store: store, startPage: .manual) { _ in }
            case .tailnetSignIn:
                TailnetSignInSheetView(store: store, mac: Self.studio)
            case .displayFocus, .displayFocusOff, .displayFocusTwo, .displayFocusRefused, .displayFocusViewOnly,
                 .displayFocusOldMac, .displayFocusBlackScreens:
                DisplayFocusSheetView(store: store, displays: Self.displays(for: fixture)) {}
                    .onAppear {
                        store.closeWindows()
                        Self.showWindows(for: fixture, in: store)
                    }
            case .gestureList:
                GestureGuideSheetView(store: store) {}
            case .toolbarEditor:
                ToolbarEditorSheetView(store: store) {}
            case .cloudflareAccess:
                CloudflareAuthSheetView(store: store, hostname: "mac.example.com") {}
            }
        }

        private static func makeStore(for fixture: SheetFixture) -> WorkspaceStore {
            let backend = InMemoryClientKeychainBackend()
            let preferences = InMemoryClientPreferenceBackend()
            let lock = FaceIDLockController(
                authPort: FixedBiometryFixturePort(biometry: .faceID),
                preferences: preferences
            )
            let store = WorkspaceStore(
                hostStore: PairedHostStore(backend: backend),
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
                store.activeTransport = QuietTransport()
                store.activeConnectedHostPublicKeyHex = studio.publicKeyHex
                if let signInURL = URL(string: "https://login.tailscale.com/a/1a2b3c4d5e") {
                    store.tailnetNodeState = .awaitingLogin(signInURL, reason: .notSignedIn)
                }
            case .displayFocusOff:
                connect(store, displays: displays(for: fixture))
                store.activeDisplayID = 1
                showWindows(for: fixture, in: store)
            case .displayFocus, .displayFocusTwo, .displayFocusRefused, .displayFocusViewOnly, .displayFocusOldMac,
                 .displayFocusBlackScreens:
                connect(store, isInputEnabled: fixture != .displayFocusViewOnly)
                showVetroDisplay(in: store)
                showWindows(for: fixture, in: store)
            case .toolbarEditor:
                store.setToolbarHoldAction(.systemAction(.spotlight), forKeyID: "esc")
                store.setToolbarHoldAction(.shortcut(.copy), forKeyID: "system-\(SystemAction.missionControl.rawValue)")
            case .pairMacFound:
                store.connectionState = .pairing(provisionalSAS: nil)
            case .pairMacDigits:
                store.connectionState = .pairing(provisionalSAS: "482913")
            case .pairMac, .pairMacPaired, .pairMacCameraOff, .pairMacNoCamera, .pairMacManual, .gestureList,
                 .cloudflareAccess:
                break
            }
            return store
        }

        private static func connect(
            _ store: WorkspaceStore,
            displays: [DisplayDescriptor] = displays,
            isInputEnabled: Bool = true
        ) {
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: displays,
                hostInputEnabled: isInputEnabled
            )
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

        private static func showWindows(for fixture: SheetFixture, in store: WorkspaceStore) {
            let layout: WindowLayout = switch fixture {
            case .displayFocusTwo: .two(11, 12)
            case .displayFocusOff: .none
            default: .one(11)
            }
            let windows = windows(on: fixture == .displayFocusOff ? 1 : 3)
            guard fixture != .displayFocusOldMac else {
                store.displayFocusState.availableWindows = windows.map(\.window)
                return
            }
            let welcome = FailoverWelcomePayload(
                hostName: "Studio Mac",
                displays: displays,
                inputEnabled: fixture != .displayFocusViewOnly,
                features: fixture == .displayFocusBlackScreens
                    ? .v1Baseline.subtracting(.onlyThisDisplay)
                    : .v1Baseline.subtracting(.blackScreens)
            )
            if let machine = try? store.makeNegotiatedFailoverStateMachine(
                peerID: String(repeating: "a", count: 64),
                welcome: welcome
            ) {
                store.sessionStateMachine = machine
            }
            store.deviceDisplay.blackScreens.isOn = fixture == .displayFocusBlackScreens
            store.productivity.windows.board = try? WindowBoard(revision: 1, layout: layout, windows: windows)
            if fixture == .displayFocusRefused {
                store.productivity.windows.problem = .refused(.tooLarge, app: "Mail")
            }
        }

        private static func windows(on display: UInt32) -> [BoardWindow] {
            [
                (UInt32(11), "Shopping List", "Notes", display),
                (UInt32(12), "Inbox", "Mail", display),
                (UInt32(13), "Downloads", "Finder", UInt32(1)),
                (UInt32(14), "Calendar", "Calendar", UInt32(1))
            ].compactMap { window in
                guard let identity = try? WindowIdentity(windowID: window.0, ownerPID: 400, catalogRevision: 1),
                      let descriptor = try? WindowDescriptor(
                          identity: identity,
                          title: window.1,
                          applicationName: window.2,
                          bundleID: nil,
                          availability: .visible
                      )
                else {
                    return nil
                }
                return BoardWindow(window: descriptor, displayID: window.3)
            }
        }
    }
#endif
