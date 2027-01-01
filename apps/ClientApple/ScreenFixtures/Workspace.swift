#if DEBUG
    import CoreProtocol
    import SwiftUI
    import TransportCore

    enum WorkspaceFixture: View {
        case split
        case splitTrackpad
        case splitTouch
        case splitTouchKeyboard
        case functionKeys
        case spaceClick
        case fullTouch
        case fullPointer
        case fullDisplay
        case fullKeyboard
        case fan
        case macPanel
        case macPanelViewOnly
        case macPanelBlackScreens
        case commands
        case commandsStart
        case shortcutEditor
        case tabletop
        case surfaceNotice
        case blocked
        case locked
        case macPrompt
        case practice
        case practiceTouch
        case hold
        case holdCorner
        case hint
        case phoneKeyboard
        case phoneKeyboardFull
        case simulator
        case pencil
        case gamepad
        case gamepadPlaces
        case gamepadSettings
        case macPanelSimulator
        case held
        case heldLong
        case heldOffline
        case heldPlain

        var body: some View {
            MadeOnce { WorkspaceFixtureScreen(fixture: self) }
        }

        fileprivate var previewTouch: UnitPoint? {
            [.splitTrackpad, .spaceClick, .tabletop].contains(self) ? UnitPoint(x: 0.62, y: 0.44) : nil
        }

        fileprivate var scene: SampleDesktop.Scene {
            switch self {
            case .gamepad, .gamepadPlaces, .gamepadSettings: .walk
            case .pencil: .drawing
            default: .windows
            }
        }

        fileprivate var setup: ScreenSetup {
            switch self {
            case .split, .functionKeys, .spaceClick, .tabletop, .surfaceNotice, .blocked, .locked, .fan, .macPanel,
                 .macPanelViewOnly, .commands, .commandsStart, .shortcutEditor, .practice, .macPanelBlackScreens,
                 .macPanelSimulator, .macPrompt, .held, .heldLong, .heldOffline, .heldPlain:
                ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)
            case .splitTouch: ScreenSetup(model: .touch, view: .split, isKeyboardShown: false)
            case .splitTouchKeyboard: ScreenSetup(model: .touch, view: .split, isKeyboardShown: true)
            case .splitTrackpad: ScreenSetup(model: .pointer, view: .split, isKeyboardShown: false)
            case .gamepad, .gamepadPlaces, .gamepadSettings:
                ScreenSetup(model: .touch, view: .full, isKeyboardShown: false, hasGamepad: true)
            case .fullTouch, .practiceTouch, .hold, .holdCorner, .hint, .simulator, .pencil:
                ScreenSetup(model: .touch, view: .full, isKeyboardShown: false)
            case .fullPointer, .fullDisplay: ScreenSetup(model: .pointer, view: .full, isKeyboardShown: false)
            case .fullKeyboard: ScreenSetup(model: .pointer, view: .full, isKeyboardShown: true)
            case .phoneKeyboard:
                ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true, keyboard: .phone)
            case .phoneKeyboardFull:
                ScreenSetup(model: .touch, view: .full, isKeyboardShown: true, keyboard: .phone)
            }
        }
    }

    private struct WorkspaceFixtureFlags {
        let isViewOnly: Bool
        let showsFullPicture: Bool
        let showShortcutBar: Bool
        let showsUnlabeledButtonControl: Bool
        let plantsUnlabeledSheetButton: Bool
        let showsKeptCommands: Bool
        let isLeftHanded: Bool
        let showsSpeedCard: Bool
        let hasLockedDrag: Bool
        let hasTwoDisplays: Bool

        init(arguments: [String]) {
            isViewOnly = arguments.contains("--vetro-ui-test-view-only")
            showsFullPicture = arguments.contains("--vetro-ui-test-full-picture")
            showShortcutBar = arguments.contains("--vetro-ui-test-shortcut-bar")
            showsUnlabeledButtonControl = arguments.contains("--vetro-ui-test-unlabeled-button")
            plantsUnlabeledSheetButton = arguments.contains("--vetro-ui-test-unlabeled-sheet-button")
            showsKeptCommands = arguments.contains("--vetro-ui-test-kept-command")
            isLeftHanded = arguments.contains("--vetro-ui-test-left-handed")
            showsSpeedCard = arguments.contains("--vetro-ui-test-speed-card")
            hasTwoDisplays = arguments.contains("--vetro-ui-test-two-displays")
            hasLockedDrag = arguments.contains("--vetro-ui-test-drag-lock")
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
            Self.showDevices(for: fixture, in: initialStore)
            _store = State(initialValue: initialStore)
        }

        var body: some View {
            GeometryReader { proxy in
                WorkspaceRootView(
                    store: store,
                    foldObservationOverride: foldObservation(in: proxy.size),
                    observesHardwareInput: false,
                    isToolFanOpen: fixture == .fan,
                    isMacPanelPresented: [
                        .macPanel, .macPanelViewOnly, .macPanelBlackScreens, .macPanelSimulator
                    ].contains(fixture)
                )
            }
            .background {
                if flags.plantsUnlabeledSheetButton {
                    UnlabeledSheetButton()
                }
            }
            .overlay(alignment: .topTrailing) {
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
            .environment(
                \.noticeTimes,
                store.inputBlockReason == nil ? NoticeTimes() : NoticeTimes(short: .seconds(600), long: .seconds(600))
            )
            .environment(\.keyboardPreviewLayer, fixture == .functionKeys ? .function : nil)
            .task {
                _ = try? await hostStore.saveHost(studioHost)
                await store.loadPairedHosts()
                if fixture == .phoneKeyboard || fixture == .phoneKeyboardFull {
                    try? await Task.sleep(for: .seconds(1))
                    store.showComposition("にほんご")
                }
                await loseTheConnection()
            }
        }

        private func loseTheConnection() async {
            let isOffline = fixture == .heldOffline
            guard isOffline || [.held, .heldLong, .heldPlain].contains(fixture) else {
                return
            }
            try? await Task.sleep(for: .milliseconds(700))
            store.privacy.cover = fixture == .heldPlain ? .plain : .soft
            store.failoverTargetHost = studioHost
            store.holdPlace(of: studioHost, reconnects: true)
            if fixture == .heldLong {
                store.heldPlace?.startedAt = .now - HeldPlace.patience
            }
            store.connectionState = isOffline ? .disconnected : .reconnecting(hostName: studioHost.hostName)
            store.failoverStatus = isOffline
                ? .waitingForNetwork(hostName: studioHost.hostName)
                : .reconnecting(hostName: studioHost.hostName, activeRoute: nil, cycle: 2, maxCycles: 5)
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

        private static func showGuide(for fixture: WorkspaceFixture, in store: WorkspaceStore) {
            switch fixture {
            case .practice, .practiceTouch:
                store.startPracticeIfNeeded()
            case .hold:
                store.touchAndToolbar.practice = FirstPractice().finishing(.click).finishing(.scroll)
                    .finishing(.type)
                store.showPictureHold(PictureHold(number: 2, point: CGPoint(x: 130, y: 430), selectsText: false))
            case .holdCorner:
                store.touchAndToolbar.practice = FirstPractice().finishing(.click)
                store.showPictureHold(PictureHold(number: 2, point: CGPoint(x: 14, y: 326), selectsText: true))
            case .hint:
                store.touchAndToolbar.hasEndedPractice = true
                store.noteUse(of: .tool(.touch))
            default:
                break
            }
        }

        private static func movePointer(in store: WorkspaceStore) {
            let points = [CGPoint(x: 100, y: 100), CGPoint(x: 160, y: 90)]
            let samples = points.map { [TrackpadTouchSample(id: 1, location: $0)] }
            _ = store.trackpadEngine.touchesBegan(samples[0], at: 0, cursor: &store.cursorState)
            _ = store.trackpadEngine.touchesMoved(
                samples[1],
                at: 0.1,
                surface: store.pointerSurface(in: CGRect(x: 0, y: 0, width: 402, height: 201)),
                cursor: &store.cursorState
            )
        }

        private static func showDevices(for fixture: WorkspaceFixture, in store: WorkspaceStore) {
            guard [.simulator, .macPanelSimulator, .pencil, .gamepad, .gamepadPlaces, .gamepadSettings]
                .contains(fixture)
            else {
                return
            }
            let features: ProtocolFeatureSet = fixture == .gamepad || fixture == .gamepadSettings
                ? .v1Baseline.union(.directGamepad) : .v1Baseline
            store.sessionStateMachine = (try? FixtureSession.agreed(features: features)) ?? store.sessionStateMachine
            let hasSimulator = [.simulator, .macPanelSimulator].contains(fixture)
            store.productivity.devices = ClientDevices(
                simulator: hasSimulator ? .ready : .needsNewerXcode,
                pictureTool: hasSimulator ? .simulatorFingers : fixture == .pencil ? .pencil : nil,
                gamepad: ClientGamepad(
                    isMoving: fixture == .gamepadPlaces,
                    isSheetPresented: fixture == .gamepadSettings
                )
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
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                connectionCheckProber: { _, _, _, _ in 8 },
                dualWSSCheckProber: { _, _, _, _ in 41 },
                networkPathMonitor: nil,
                productivityConfig: ClientProductivityConfiguration(menuAnswerLimit: .seconds(3600))
            )
            store.activeConnectedHostPublicKeyHex = host.publicKeyHex
            let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
            let second = DisplayDescriptor(id: 2, name: "Built-in Display", width: 1512, height: 982, scaleFactor: 2)
            if flags.hasTwoDisplays { store.activeDisplayID = display.id }
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: flags.hasTwoDisplays ? [display, second] : [display],
                hostInputEnabled: !flags.isViewOnly && fixture != .macPanelViewOnly
            )
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            if flags.showShortcutBar { store.setShortcutBarVisible(true) }
            if fixture == .phoneKeyboard || fixture == .phoneKeyboardFull {
                store.sessionStateMachine = (try? FixtureSession.agreed()) ?? store.sessionStateMachine
            }
            var setup = flags.showsFullPicture ? WorkspaceFixture.fullTouch.setup : fixture.setup
            setup.hasGamepad = fixture.setup.hasGamepad
            store.applyScreenSetup(setup)
            if fixture == .spaceClick || fixture == .tabletop {
                movePointer(in: store)
            }
            showHand(flags, in: store)
            showGuide(for: fixture, in: store)
            store.deviceDisplay.blackScreens.isOn = fixture == .macPanelBlackScreens
            showBlock(for: fixture, in: store)
            FixturePicture.present(
                on: store.videoRenderer,
                size: fixture == .fullDisplay ? CGSize(width: 1608, height: 3000) : CGSize(width: 2560, height: 1600),
                scene: fixture.scene
            )
            if fixture == .macPanel || fixture == .macPanelViewOnly {
                if ProcessInfo.processInfo.arguments.contains("--vetro-ui-test-notifications") {
                    let (past, mac) = (Date.now.addingTimeInterval(-90000), host.publicKeyHex)
                    let (denied, approved) = (UUID(), UUID())
                    store.history.record(.alert, of: mac, reference: denied, at: past)
                    store.history.record(.requested, of: mac, reference: denied, at: past.addingTimeInterval(30))
                    store.history.record(.denied, of: mac, reference: denied, at: past.addingTimeInterval(40))
                    store.history.record(.requested, of: mac, reference: approved)
                    store.history.record(.approved, of: mac, reference: approved)
                }
                store.sessionStateMachine = (try? FixtureSession.agreed()) ?? store.sessionStateMachine
            }
            showCommands(for: fixture, flags: flags, in: store)
            if fixture == .surfaceNotice {
                store.displayFocusState.surfaceNoticeBanner = """
                Vetro does not know what the Mac shows. Choose a display in Windows.
                """
            }
            return store
        }

        private static func showHand(_ flags: WorkspaceFixtureFlags, in store: WorkspaceStore) {
            store.screenState.isLeftHanded = flags.isLeftHanded
            store.screenState.isSpeedCardOpen = flags.showsSpeedCard
            if flags.hasLockedDrag {
                _ = store.trackpadEngine.lockDrag(cursor: &store.cursorState)
                movePointer(in: store)
                _ = store.trackpadEngine.touchesEnded(
                    [TrackpadTouchSample(id: 1, location: .zero)], at: 1, cursor: &store.cursorState
                )
            }
        }

        private static func showBlock(for fixture: WorkspaceFixture, in store: WorkspaceStore) {
            if fixture == .blocked {
                store.sessionStateMachine = (try? FixtureSession.agreed()) ?? store.sessionStateMachine
                store.handleIncomingInputBlock(.passwordField)
            }
            if fixture == .locked {
                store.handleIncomingInputBlock(.screenLocked)
                store.sessionStateMachine = (try? FixtureSession.agreed()) ?? store.sessionStateMachine
                store.macUnlockState.hostLockState = HostLockStatePayload(
                    isScreenLocked: true,
                    isRemoteUnlockEnabled: false,
                    isRemoteUnlockConfigured: false
                )
            }
            if fixture == .macPrompt {
                store.handleIncomingMacPrompt(.password)
            }
        }

        private static func showCommands(
            for fixture: WorkspaceFixture,
            flags: WorkspaceFixtureFlags,
            in store: WorkspaceStore
        ) {
            if fixture == .shortcutEditor {
                store.setShortcutBarVisible(true)
                store.handleIncomingFrontmostApp(try? FrontmostAppBundleID("com.apple.Safari"))
                store.openShortcutEditor()
            }
            guard fixture == .commands || fixture == .commandsStart || flags.showsKeptCommands else {
                return
            }
            store.setShortcutBarVisible(true)
            store.productivity.menus = MenuFixture.state(
                isSheetPresented: !flags.showsKeptCommands,
                hasWord: fixture == .commands
            )
            MenuFixture.pinned.forEach { store.setKept(true, $0) }
            store.productivity.frontmostAppBundleID = try? FrontmostAppBundleID(MenuFixture.appID)
            store.sessionStateMachine = (try? FixtureSession.agreed()) ?? store.sessionStateMachine
        }
    }

    enum FixtureSession {
        static func agreed(features: ProtocolFeatureSet = .v1Baseline) throws -> SessionStateMachine {
            var session = SessionStateMachine(role: .client, requiresNegotiation: true, localFeatures: features)
            try session.completeHandshake(peerID: "studio-mac", inputEnabled: true)
            let welcome = WelcomePayload(hostName: "Studio Mac", displays: [], inputEnabled: true, features: features)
            _ = try session.handleIncomingFrame(WireFrame(
                channel: .control,
                payload: ControlMessage.welcome(welcome).encode()
            ))
            return session
        }
    }

    enum MenuFixture {
        static let appID = "com.apple.TextEdit"

        static var pinned: [MenuCommandName] {
            guard let app = try? FrontmostAppBundleID(appID) else {
                return []
            }
            return ["Save As…", "Save"].compactMap { try? MenuCommandName(app: app, path: ["File", $0]) }
        }

        static func state(isSheetPresented: Bool, hasWord: Bool) -> ClientMenuState {
            guard let bundleID = try? FrontmostAppBundleID(appID),
                  let app = try? MenuApp(bundleID: bundleID, name: "TextEdit")
            else {
                return ClientMenuState()
            }
            let rows = [
                row(app, ["File", "Save"], [.command], "S"),
                row(app, ["File", "Save As…"], [.option, .shift, .command], "S"),
                row(app, ["File", "Export as PDF…"], nil, nil),
                row(app, ["File", "Revert To", "Last Saved"], nil, nil, isAvailable: false),
                row(app, ["Edit", "Spelling and Grammar", "Check Document Now"], [.command], ";")
            ].compactMap(\.self)
            let matches = try? MenuMatches(app: app, rows: rows, hasMore: true)
            return ClientMenuState(
                isSheetPresented: isSheetPresented,
                word: hasWord ? "sa" : "",
                outcome: hasWord ? matches.map(MenuSearchOutcome.found) : nil,
                keptRows: Dictionary(uniqueKeysWithValues: rows.prefix(2).map { row in
                    let isAvailable = row.command.title == "Save"
                    return (row.command, MenuCommandMatch(
                        command: row.command,
                        isAvailable: isAvailable,
                        shortcut: row.shortcut
                    ))
                })
            )
        }

        private static func row(
            _ app: MenuApp,
            _ path: [String],
            _ modifiers: KeyModifiers?,
            _ key: String?,
            isAvailable: Bool = true
        ) -> MenuCommandMatch? {
            guard let command = try? MenuCommandName(app: app.bundleID, path: path) else {
                return nil
            }
            let shortcut = modifiers.flatMap { held in key.flatMap { try? MenuShortcut(modifiers: held, key: $0) } }
            return MenuCommandMatch(command: command, isAvailable: isAvailable, shortcut: shortcut)
        }
    }
#endif
