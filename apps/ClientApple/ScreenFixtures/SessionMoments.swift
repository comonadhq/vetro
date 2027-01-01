#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum SessionMomentFixture: View {
        case practiceBigger
        case pencilOffer
        case clipboardReady
        case commandsEmpty
        case commandSent

        var body: some View {
            MadeOnce { SessionMomentScreen(fixture: self) }
        }
    }

    private struct SessionMomentScreen: View {
        @State private var store: WorkspaceStore

        init(fixture: SessionMomentFixture) {
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            WorkspaceRootView(store: store)
                .environment(\.noticeTimes, NoticeTimes(short: .seconds(600), long: .seconds(600)))
        }

        private static func makeStore(for fixture: SessionMomentFixture) -> WorkspaceStore {
            let store = WorkspaceStore(
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil,
                productivityConfig: ClientProductivityConfiguration(menuAnswerLimit: .seconds(3600))
            )
            store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            store.sessionStateMachine = (try? FixtureSession.agreed()) ?? store.sessionStateMachine
            store.screenState.isAskOnMac = true
            store.applyScreenSetup(setup(for: fixture))
            FixturePicture.present(
                on: store.videoRenderer,
                size: CGSize(width: 2560, height: 1600),
                scene: fixture == .pencilOffer ? .drawing : .windows
            )
            show(fixture, in: store)
            return store
        }

        private static func setup(for fixture: SessionMomentFixture) -> ScreenSetup {
            switch fixture {
            case .pencilOffer: ScreenSetup(model: .touch, view: .full, isKeyboardShown: false)
            case .practiceBigger, .clipboardReady, .commandsEmpty, .commandSent:
                ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)
            }
        }

        private static func show(_ fixture: SessionMomentFixture, in store: WorkspaceStore) {
            switch fixture {
            case .practiceBigger:
                store.touchAndToolbar.practice = FirstPractice().finishing(.move).finishing(.click)
            case .pencilOffer:
                store.productivity.devices.offersPencil = true
            case .clipboardReady:
                store.productivity.clipboardPushStatus = .applied
            case .commandsEmpty:
                store.productivity.frontmostAppBundleID = try? FrontmostAppBundleID(MenuFixture.appID)
                store.productivity.menus.isSheetPresented = true
            case .commandSent:
                MenuFixture.pinned.last.map { store.productivity.menus.ran($0) }
            }
        }
    }

    extension MenuFixture {
        private static var recent: [MenuCommandName] {
            guard let app = try? FrontmostAppBundleID(appID) else {
                return []
            }
            return [["Edit", "Spelling and Grammar", "Check Document Now"], ["File", "Export as PDF…"]]
                .compactMap { try? MenuCommandName(app: app, path: $0) }
        }

        @MainActor
        static func showStart(in store: WorkspaceStore) {
            recent.forEach { store.productivity.menus.ran($0) }
            store.dismissMenuNotice()
            guard let key = store.activeConnectedHostPublicKeyHex, let window = try? WindowDescriptor(
                identity: WindowIdentity(windowID: 1, ownerPID: 9, catalogRevision: 1),
                title: "Notes",
                applicationName: "TextEdit",
                bundleID: appID,
                availability: .visible
            )
            else {
                return
            }
            store.firstScreen.windows[key] = RecentWindows(
                all: [RecentWindow(window)], frontApp: appID, atUnixSeconds: store.clock()
            )
        }
    }

    @MainActor
    extension WorkspaceFixture {
        func showNotice(of host: PairedHostRecord, in store: WorkspaceStore) {
            switch self {
            case .fileDrop:
                store.productivity.fileTransferMac = host
                store.productivity.fileTransferProgress = .saved(fileName: "Field Notes.pdf")
            case .sleep:
                store.productivity.isSleepConfirmationPresented = true
            case .surfaceNotice:
                store.displayFocusState.surfaceNoticeBanner = """
                Vetro does not know what the Mac shows. Choose a display in Windows.
                """
            default:
                break
            }
        }
    }
#endif
