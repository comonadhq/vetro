#if DEBUG
    import SwiftUI

    struct ClientGalleryLaunch {
        let screen: ClientScreen
        let colorScheme: ColorScheme
    }

    struct ClientScreenGallery: View {
        @Environment(\.colorScheme) private var colorScheme
        @State private var screen: ClientScreen
        @State private var lastOpenedURL = ""

        init(screen: ClientScreen) {
            _screen = State(initialValue: screen)
            ScreenNotice.start()
        }

        private var capturesOpenedURLs: Bool {
            ProcessInfo.processInfo.arguments.contains("--vetro-ui-test-capture-urls")
        }

        var body: some View {
            galleryContent
                .overlay(alignment: .topLeading) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityElement()
                        .accessibilityIdentifier("vetro.screen.\(screen.rawValue)")
                        .accessibilityValue(colorScheme == .dark ? "dark" : "light")
                }
                .overlay(alignment: .topTrailing) {
                    if capturesOpenedURLs {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .accessibilityElement()
                            .accessibilityIdentifier("vetro.uiTest.lastOpenedURL")
                            .accessibilityLabel("Last Opened URL")
                            .accessibilityValue(lastOpenedURL)
                    }
                }
                .onOpenURL { url in
                    if let requested = ClientScreen(testURL: url) {
                        screen = requested
                    }
                }
                .modifier(ScreenNotice { screen = $0 })
        }

        @ViewBuilder private var galleryContent: some View {
            if capturesOpenedURLs {
                fixture
                    .environment(
                        \.openURL,
                        OpenURLAction { url in
                            lastOpenedURL = url.absoluteString
                            return .handled
                        }
                    )
            } else {
                fixture
            }
        }

        @ViewBuilder private var fixture: some View {
            switch screen {
            case .workspaceSplit: WorkspaceFixture.split
            case .workspaceSplitTrackpad: WorkspaceFixture.splitTrackpad
            case .workspaceSplitTouch: WorkspaceFixture.splitTouch
            case .workspaceSplitTouchKeyboard: WorkspaceFixture.splitTouchKeyboard
            case .workspaceFunctionKeys: WorkspaceFixture.functionKeys
            case .workspaceSpaceClick: WorkspaceFixture.spaceClick
            case .workspaceFullTouch: WorkspaceFixture.fullTouch
            case .workspaceFullPointer: WorkspaceFixture.fullPointer
            case .workspaceFullDisplay: WorkspaceFixture.fullDisplay
            case .workspaceFullKeyboard: WorkspaceFixture.fullKeyboard
            case .workspaceFullDisplayKeyboard: PictureFixture.fullDisplayKeyboard
            case .workspaceZoomed: PictureFixture.zoomed
            case .workspaceZoomedTrackpad: PictureFixture.zoomedTrackpad
            case .workspaceTrackpadWord: PictureFixture.trackpadWord
            case .workspaceFitOffer: FitFixture.offer
            case .workspaceFitting: FitFixture.working
            case .workspaceFitted: FitFixture.fitted
            case .workspaceFan: WorkspaceFixture.fan
            case .workspaceMacPanel: WorkspaceFixture.macPanel
            case .workspaceMacPanelViewOnly: WorkspaceFixture.macPanelViewOnly
            case .workspaceMacPanelBlackScreens: WorkspaceFixture.macPanelBlackScreens
            case .workspaceMacCare: WorkspaceFixture.macCare
            case .workspaceCommands: WorkspaceFixture.commands
            case .workspaceCommandsStart: WorkspaceFixture.commandsStart
            case .workspaceCommandsAskOff: WorkspaceFixture.commandsAskOff
            case .workspaceCommandsEmpty: SessionMomentFixture.commandsEmpty
            case .workspaceCommandSent: SessionMomentFixture.commandSent
            case .workspaceShortcutEditor: WorkspaceFixture.shortcutEditor
            case .workspaceMacChoices: MadeOnce { MacSwitchFixture(step: .choices) }
            case .workspaceConnecting: MadeOnce { MacSwitchFixture(step: .connecting) }
            case .workspaceConnectingSlow: MadeOnce { MacSwitchFixture(step: .slow) }
            case .workspaceTabletop: WorkspaceFixture.tabletop
            case .surfaceNotice: WorkspaceFixture.surfaceNotice
            case .workspaceKeyboards: WorkspaceFixture.keyboards
            case .workspaceFileDrop: WorkspaceFixture.fileDrop
            case .workspaceSleep: WorkspaceFixture.sleep
            case .workspaceBlocked: WorkspaceFixture.blocked
            case .workspaceLocked: WorkspaceFixture.locked
            case .workspaceLockedReady: WorkspaceFixture.lockedReady
            case .workspaceLockedMissed: WorkspaceFixture.lockedMissed
            case .workspaceViewOnly: WorkspaceFixture.viewOnly
            case .workspaceStopped: WorkspaceFixture.stopped
            case .workspaceNoScreen: WorkspaceFixture.noScreen
            case .workspaceFanBlocked: WorkspaceFixture.fanBlocked
            case .workspacePassword: WorkspaceFixture.password
            case .macPrompt: WorkspaceFixture.macPrompt
            case .workspacePractice: WorkspaceFixture.practice
            case .workspacePracticeTouch: WorkspaceFixture.practiceTouch
            case .workspacePracticeBigger: SessionMomentFixture.practiceBigger
            case .workspaceHold: WorkspaceFixture.hold
            case .workspaceHoldCorner: WorkspaceFixture.holdCorner
            case .workspaceHint: WorkspaceFixture.hint
            case .workspacePhoneKeyboard: WorkspaceFixture.phoneKeyboard
            case .workspacePhoneKeyboardFull: WorkspaceFixture.phoneKeyboardFull
            case .workspaceSimulator: WorkspaceFixture.simulator
            case .workspacePencil: WorkspaceFixture.pencil
            case .workspacePencilOffer: SessionMomentFixture.pencilOffer
            case .workspaceGamepad: WorkspaceFixture.gamepad
            case .workspaceGamepadFan: WorkspaceFixture.gamepadFan
            case .workspaceGamepadPlaces: WorkspaceFixture.gamepadPlaces
            case .workspaceGamepadSettings: WorkspaceFixture.gamepadSettings
            case .workspaceMacPanelSimulator: WorkspaceFixture.macPanelSimulator
            case .workspaceHeld: WorkspaceFixture.held
            case .workspaceHeldLong: WorkspaceFixture.heldLong
            case .workspaceHeldOffline: WorkspaceFixture.heldOffline
            case .workspaceHeldPlain: WorkspaceFixture.heldPlain
            case .approvalStrip: ApprovalFixture.strip
            case .approvalPanel: ApprovalFixture.panel
            case .approvalPanelFull: ApprovalFixture.panelFull
            case .approvalInSettings: ApprovalFixture.inSettings
            case .approvalInMacPanel: ApprovalFixture.inMacPanel
            case .approvalEnded: ApprovalFixture.ended
            case .approvalPairAgain: ApprovalFixture.pairAgain
            case .approvalCommandStrip: ApprovalFixture.commandStrip
            case .approvalCommand: ApprovalFixture.command
            case .approvalCommandLong: ApprovalFixture.commandLong
            case .approvalCommandDone: ApprovalFixture.commandDone
            case .approvalUnlockFailed: ApprovalFixture.unlockFailed
            case .approvalBrief: ApprovalFixture.brief
            case .approvalOverPage: ApprovalFixture.overPage
            case .approvalLocked: ApprovalFixture.locked
            case .approvalMacPrompt: ApprovalFixture.macPrompt
            case .jobRunning: JobFixture.running
            case .jobAsks: JobFixture.asks
            case .jobQuestion: JobFixture.question
            case .jobQuestionRequest: JobFixture.questionRequest
            case .jobOpenOnly: JobFixture.openOnly
            case .jobDone: JobFixture.done
            case .jobInWindows: JobFixture.inWindows
            case .askLooking: AskFixture.looking
            case .askChoose: AskFixture.choose
            case .askText: AskFixture.text
            case .askStep: AskFixture.step
            case .askStepByAI: AskFixture.stepByAI
            case .askFinger: AskFixture.finger
            case .askEnded: AskFixture.ended
            case .askTwoStrips: AskFixture.twoStrips
            case .askTextTooLong: AskFixture.textTooLong
            case .askLost: AskFixture.lost
            case .askCompose: MadeOnce { AskComposeFixture(step: .rest) }
            case .askComposeListening: MadeOnce { AskComposeFixture(step: .listening) }
            case .askComposeMissingFile: MadeOnce { AskComposeFixture(step: .missingFile) }
            case .askComposeDownload: MadeOnce { AskComposeFixture(step: .download) }
            case .askComposeRefused: MadeOnce { AskComposeFixture(step: .refused) }
            case .pairMac: SheetFixture.pairMac
            case .pairMacFound: SheetFixture.pairMacFound
            case .pairMacDigits: SheetFixture.pairMacDigits
            case .pairMacPaired: SheetFixture.pairMacPaired
            case .pairMacCameraOff: SheetFixture.pairMacCameraOff
            case .pairMacNoCamera: SheetFixture.pairMacNoCamera
            case .pairMacManual: SheetFixture.pairMacManual
            case .tailnetSignIn: SheetFixture.tailnetSignIn
            case .tailnetSignedIn: LobbyFixture.signedIn
            case .awayAccess: LobbyFixture.awayPage
            case .awayAccessHere: LobbyFixture.awayPageHere
            case .dictationLanguages: MadeOnce { DictationFixture(step: .sheet) }
            case .dictationKey: MadeOnce { DictationFixture(step: .key) }
            case .dictationListening: MadeOnce { DictationFixture(step: .listening) }
            case .dictationQuestion: MadeOnce { DictationFixture(step: .question) }
            case .dictationDownload: MadeOnce { DictationFixture(step: .download) }
            case .displayFocus: SheetFixture.displayFocus
            case .displayFocusOff: SheetFixture.displayFocusOff
            case .displayFocusTwo: SheetFixture.displayFocusTwo
            case .displayFocusRefused: SheetFixture.displayFocusRefused
            case .displayFocusViewOnly: SheetFixture.displayFocusViewOnly
            case .displayFocusOldMac: SheetFixture.displayFocusOldMac
            case .displayFocusBlackScreens: SheetFixture.displayFocusBlackScreens
            case .gestureList: SheetFixture.gestureList
            case .toolbarEditor: SheetFixture.toolbarEditor
            case .macResources: ResourcesFixture.macResources
            case .macUpdate: HostUpdateFixture.macUpdate
            case .freeUpSpaceScan: CareFixture.scan
            case .freeUpSpace: CareFixture.list
            case .freeUpSpaceHome: CareFixture.home
            case .freeUpSpaceGroup: CareFixture.group
            case .freeUpSpaceCleaning: CareFixture.cleaning
            case .freeUpSpaceResult: CareFixture.result
            case .freeUpSpacePartial: CareFixture.partialResult
            case .freeUpSpaceTooOld: CareFixture.tooOld
            case .freeUpSpaceOldMac: CareFixture.oldMac
            case .macStatusWidgets: MacStatusFixture.numbers
            case .macStatusWidgetsMore: MacStatusFixture.others
            case .macStatusHome: MacStatusFixture.home
            case .appPreview: CareFixture.appPreview
            case .cloudflareAccess: SheetFixture.cloudflareAccess
            case .privacyLock: PrivacyCoverFixture.locked
            case .privacyLockNoMatch: PrivacyCoverFixture.noMatch
            case .privacyLockNotAllowed: PrivacyCoverFixture.notAllowed
            case .privacyCoverRelaxed: PrivacyCoverFixture.relaxed
            case .privacyCoverZoomed: PrivacyCoverFixture.zoomed
            case .privacyCoverPrivate: PrivacyCoverFixture.strong
            case .privacyCoverStrict: PrivacyCoverFixture.plain
            case .sendPhotos: PhotosFixture.sending
            case .sendPhotosResult: PhotosFixture.finished
            case .clipboardLargeImage: PhotosFixture.largeImage
            case .clipboardReady: SessionMomentFixture.clipboardReady
            case .notifications: MadeOnce { NotificationsFixture() }
            case .settings: SettingsFixture.root
            case .settingsDeviceGroups: SettingsFixture.deviceGroups
            case .settingsAlerts: SettingsFixture.alerts
            case .settingsAlertsOn: SettingsFixture.alertsOn
            case .settingsHelp: SettingsFixture.help
            case .settingsStart: SettingsFixture.start
            case .settingsStartScreen: SettingsFixture.startScreen
            case .settingsKeyboardTrackpad: SettingsFixture.keyboardTrackpad
            case .settingsPrivacy: SettingsFixture.privacy
            case .settingsPrivacyCustom: SettingsFixture.privacyCustom
            case .settingsPlan: SettingsFixture.plan
            case .settingsDiagnostics: SettingsFixture.diagnostics
            case .settingsAbout: SettingsFixture.about
            case .settingsNotices: SettingsFixture.notices
            case .macDetails: MacDetailsFixture.signedOut
            case .macWaysAsleep: MacDetailsFixture.asleep
            case .macWaysAway: MacDetailsFixture.away
            #if VETRO_WORD_LINE
                case .lendMicrophone: MadeOnce { LendMicrophoneFixture(step: .hint) }
                case .lendMicrophoneWords: MadeOnce { LendMicrophoneFixture(step: .words) }
                case .lendMicrophoneAskOff: MadeOnce { LendMicrophoneFixture(step: .askIsOff) }
                case .lendMicrophoneHand: MadeOnce { LendMicrophoneFixture(step: .needsAHand) }
                case .lendMicrophoneLocked: MadeOnce { LendMicrophoneFixture(step: .locked) }
                case .lendMicrophoneRefused: MadeOnce { LendMicrophoneFixture(step: .refused) }
            #endif
            case .tailscalePage: TailnetFixture.page
            case .tailnetJoinCard: TailnetFixture.joinCard
            case .upgrade: TailnetFixture.upgrade(.freeDays)
            case .upgradeAfterPairing: TailnetFixture.upgradeAfterPairing
            case .upgradeNoFreeDays: TailnetFixture.upgrade(.noFreeDays)
            case .upgradeEnded: TailnetFixture.upgrade(.ended)
            case .upgradeCancel: TailnetFixture.upgrade(.cancel)
            case .upgradePaymentFailed: TailnetFixture.upgrade(.paymentFailed)
            case .connectionCheck: TailnetFixture.connectionCheck
            case .lobby: LobbyFixture.populated
            case .lobbyEmpty: LobbyFixture.empty
            case .lobbyFound: LobbyFixture.found
            case .lobbySent: LobbyFixture.sent
            case .lobbyNetworkOff: LobbyFixture.networkOff
            case .lobbySameWiFi: LobbyFixture.sameWiFi
            case .lobbyAway: LobbyFixture.away
            case .lobbyBack: LobbyFixture.back
            case .lobbySearch: LobbyFixture.search
            case .lobbySearchEmpty: LobbyFixture.searchEmpty
            case .lobbyAsleep: LobbyFixture.asleep
            case .lobbyAsleepNoWake: LobbyFixture.asleepNoWake
            case .lobbyTrying: LobbyFixture.trying
            case .lobbyPairAgain: LobbyFixture.pairAgain
            case .lobbyTailscaleOff: LobbyFixture.tailscaleOff
            case .lobbyNoNetwork: LobbyFixture.noNetwork
            case .lobbyWaiting: LobbyFixture.waiting
            case .lobbyReconnecting: LobbyFixture.reconnecting
            case .lobbyNarrow: MadeOnce { NarrowLobbyFixture() }
            case .lobbyHome: LobbyFixture.home
            case .lobbyChecking: LobbyFixture.checking
            case .lobbyAfterSample: MadeOnce { SampleFixture(step: .ended) }
            case .sampleMac: MadeOnce { SampleFixture(step: .open) }
            case .sampleNotice: MadeOnce { SampleFixture(step: .notice) }
            case .sampleOwnMac: MadeOnce { SampleFixture(step: .ownMac) }
            case .workspaceIPadKeyboard: IPadWorkspaceFixture.hardwareKeyboard
            case .kitSteps: KitPartsGallery.steps
            case .kitWays: KitPartsGallery.ways
            case .kitMoment: KitPartsGallery.moment
            }
        }
    }
#endif
