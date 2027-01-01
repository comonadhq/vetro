#if DEBUG
    import SwiftUI

    enum ClientScreen: String, CaseIterable, Sendable {
        case workspaceSplit = "workspace-split"
        case workspaceSplitTrackpad = "workspace-split-trackpad"
        case workspaceSplitTouch = "workspace-split-touch"
        case workspaceSplitTouchKeyboard = "workspace-split-touch-keyboard"
        case workspaceFunctionKeys = "workspace-function-keys"
        case workspaceSpaceClick = "workspace-space-click"
        case workspaceFullTouch = "workspace-full-touch"
        case workspaceFullPointer = "workspace-full-pointer"
        case workspaceFullDisplay = "workspace-full-display"
        case workspaceFullKeyboard = "workspace-full-keyboard"
        case workspaceFullDisplayKeyboard = "workspace-full-display-keyboard"
        case workspaceZoomed = "workspace-zoomed"
        case workspaceZoomedTrackpad = "workspace-zoomed-trackpad"
        case workspaceTrackpadWord = "workspace-trackpad-word"
        case workspaceFitOffer = "workspace-fit-offer"
        case workspaceFitting = "workspace-fitting"
        case workspaceFitted = "workspace-fitted"
        case workspaceFan = "workspace-fan"
        case workspaceMacPanel = "workspace-mac-panel"
        case workspaceMacPanelViewOnly = "workspace-mac-panel-view-only"
        case workspaceMacPanelBlackScreens = "workspace-mac-panel-black-screens"
        case workspaceMacCare = "workspace-mac-care"
        case workspaceCommands = "workspace-commands"
        case workspaceCommandsStart = "workspace-commands-start"
        case workspaceCommandsEmpty = "workspace-commands-empty"
        case workspaceCommandSent = "workspace-command-sent"
        case workspaceShortcutEditor = "workspace-shortcut-editor"
        case workspaceMacChoices = "workspace-mac-choices"
        case workspaceConnecting = "workspace-connecting"
        case workspaceConnectingSlow = "workspace-connecting-slow"
        case workspaceTabletop = "workspace-tabletop"
        case surfaceNotice = "surface-notice"
        case workspaceBlocked = "workspace-blocked"
        case workspaceLocked = "workspace-locked"
        case workspaceLockedReady = "workspace-locked-ready"
        case workspaceLockedMissed = "workspace-locked-missed"
        case workspaceViewOnly = "workspace-view-only"
        case workspaceStopped = "workspace-stopped"
        case workspaceNoScreen = "workspace-no-screen-access"
        case workspaceFanBlocked = "workspace-fan-blocked"
        case workspacePassword = "workspace-password"
        case macPrompt = "mac-prompt"
        case workspacePractice = "workspace-practice"
        case workspacePracticeTouch = "workspace-practice-touch"
        case workspacePracticeBigger = "workspace-practice-bigger"
        case workspaceHold = "workspace-hold"
        case workspaceHoldCorner = "workspace-hold-corner"
        case workspaceHint = "workspace-hint"
        case workspacePhoneKeyboard = "workspace-phone-keyboard"
        case workspacePhoneKeyboardFull = "workspace-phone-keyboard-full"
        case workspaceSimulator = "workspace-simulator"
        case workspacePencil = "workspace-pencil"
        case workspacePencilOffer = "workspace-pencil-offer"
        case workspaceGamepad = "workspace-gamepad"
        case workspaceGamepadFan = "workspace-gamepad-fan"
        case workspaceGamepadPlaces = "workspace-gamepad-places"
        case workspaceGamepadSettings = "workspace-gamepad-settings"
        case workspaceMacPanelSimulator = "workspace-mac-panel-simulator"
        case workspaceHeld = "workspace-held"
        case workspaceHeldLong = "workspace-held-long"
        case workspaceHeldOffline = "workspace-held-offline"
        case workspaceHeldPlain = "workspace-held-plain"
        case approvalStrip = "approval-strip"
        case approvalPanel = "approval-panel"
        case approvalPanelFull = "approval-panel-full"
        case approvalInSettings = "approval-in-settings"
        case approvalInMacPanel = "approval-in-mac-panel"
        case approvalEnded = "approval-ended"
        case approvalPairAgain = "approval-pair-again"
        case approvalCommandStrip = "approval-command-strip"
        case approvalCommand = "approval-command"
        case approvalCommandLong = "approval-command-long"
        case approvalCommandDone = "approval-command-done"
        case approvalUnlockFailed = "approval-unlock-failed"
        case approvalBrief = "approval-brief"
        case approvalOverPage = "approval-over-page"
        case approvalLocked = "approval-locked"
        case approvalMacPrompt = "approval-mac-prompt"
        case jobRunning = "job-running"
        case jobAsks = "job-asks"
        case jobQuestion = "job-question"
        case jobQuestionRequest = "job-question-request"
        case jobOpenOnly = "job-open-only"
        case jobDone = "job-done"
        case jobInWindows = "job-in-windows"
        case askLooking = "ask-looking"
        case askChoose = "ask-choose"
        case askText = "ask-text"
        case askStep = "ask-step"
        case askStepByAI = "ask-step-by-ai"
        case askFinger = "ask-finger"
        case askEnded = "ask-ended"
        case askTwoStrips = "ask-two-strips"
        case askTextTooLong = "ask-text-too-long"
        case askLost = "ask-lost"
        case askCompose = "ask-compose"
        case askComposeListening = "ask-compose-listening"
        case askComposeMissingFile = "ask-compose-missing-file"
        case askComposeDownload = "ask-compose-download"
        case askComposeRefused = "ask-compose-refused"
        case pairMac = "pair-mac"
        case pairMacFound = "pair-mac-found"
        case pairMacDigits = "pair-mac-digits"
        case pairMacPaired = "pair-mac-paired"
        case pairMacCameraOff = "pair-mac-camera-off"
        case pairMacNoCamera = "pair-mac-no-camera"
        case pairMacManual = "pair-mac-manual"
        case tailnetSignIn = "tailnet-sign-in"
        case tailnetSignedIn = "tailnet-signed-in"
        case awayAccess = "away-access"
        case awayAccessHere = "away-access-here"
        case dictationLanguages = "dictation-languages"
        case dictationKey = "dictation-key"
        case dictationListening = "dictation-listening"
        case dictationQuestion = "dictation-question"
        case dictationDownload = "dictation-download"
        case displayFocus = "display-focus"
        case displayFocusOff = "display-focus-off"
        case displayFocusTwo = "display-focus-two"
        case displayFocusRefused = "display-focus-refused"
        case displayFocusViewOnly = "display-focus-view-only"
        case displayFocusOldMac = "display-focus-old-mac"
        case displayFocusBlackScreens = "display-focus-black-screens"
        case gestureList = "gesture-list"
        case toolbarEditor = "toolbar-editor"
        case macResources = "mac-resources"
        case macUpdate = "mac-update"
        case freeUpSpaceScan = "free-up-space-scan"
        case freeUpSpace = "free-up-space"
        case freeUpSpaceHome = "free-up-space-home"
        case freeUpSpaceGroup = "free-up-space-group"
        case freeUpSpaceCleaning = "free-up-space-cleaning"
        case freeUpSpaceResult = "free-up-space-result"
        case freeUpSpacePartial = "free-up-space-partial"
        case freeUpSpaceTooOld = "free-up-space-too-old"
        case freeUpSpaceOldMac = "free-up-space-old-mac"
        case macStatusWidgets = "mac-status-widgets"
        case macStatusWidgetsMore = "mac-status-widgets-more"
        case macStatusHome = "mac-status-home"
        case appPreview = "app-preview"
        case cloudflareAccess = "cloudflare-access"
        case privacyLock = "privacy-lock"
        case privacyLockNoMatch = "privacy-lock-no-match"
        case privacyLockNotAllowed = "privacy-lock-not-allowed"
        case privacyCoverRelaxed = "privacy-cover-relaxed"
        case privacyCoverZoomed = "privacy-cover-zoomed"
        case privacyCoverPrivate = "privacy-cover-private"
        case privacyCoverStrict = "privacy-cover-strict"
        case sendPhotos = "send-photos"
        case sendPhotosResult = "send-photos-result"
        case clipboardLargeImage = "clipboard-large-image"
        case clipboardReady = "clipboard-ready"
        case notifications
        case settings
        case settingsDeviceGroups = "settings-device-groups"
        case settingsGeneral = "settings-general"
        case settingsStart = "settings-start"
        case settingsKeyboardTrackpad = "settings-keyboard-trackpad"
        case settingsPrivacy = "settings-privacy"
        case settingsPrivacyCustom = "settings-privacy-custom"
        case settingsPlan = "settings-plan"
        case settingsDiagnostics = "settings-diagnostics"
        case settingsAbout = "settings-about"
        case settingsNotices = "settings-notices"
        case macDetails = "mac-details"
        case macWaysAsleep = "mac-ways-asleep"
        case macWaysAway = "mac-ways-away"
        case tailscalePage = "tailscale-page"
        case tailnetJoinCard = "tailnet-join-card"
        case upgrade
        case upgradeAfterPairing = "upgrade-after-pairing"
        case upgradeNoFreeDays = "upgrade-no-free-days"
        case upgradeEnded = "upgrade-ended"
        case upgradeCancel = "upgrade-cancel"
        case upgradePaymentFailed = "upgrade-payment-failed"
        case connectionCheck = "connection-check"
        case lobby
        case lobbyEmpty = "lobby-empty"
        case lobbyFound = "lobby-found"
        case lobbySent = "lobby-sent"
        case lobbyNetworkOff = "lobby-network-off"
        case lobbySameWiFi = "lobby-same-wifi"
        case lobbyAway = "lobby-away"
        case lobbyBack = "lobby-back"
        case lobbySearch = "lobby-search"
        case lobbySearchEmpty = "lobby-search-empty"
        case lobbyAsleep = "lobby-asleep"
        case lobbyAsleepNoWake = "lobby-asleep-no-wake"
        case lobbyTrying = "lobby-trying"
        case lobbyPairAgain = "lobby-pair-again"
        case lobbyTailscaleOff = "lobby-tailscale-off"
        case lobbyNoNetwork = "lobby-no-network"
        case lobbyWaiting = "lobby-waiting"
        case lobbyReconnecting = "lobby-reconnecting"
        case lobbyNarrow = "lobby-narrow"
        case lobbyHome = "lobby-home"
        case lobbyChecking = "lobby-checking"
        case workspaceIPadKeyboard = "workspace-ipad-keyboard"
        case kitSteps = "kit-steps"
        case kitWays = "kit-ways"
        case kitMoment = "kit-moment"
    }

    extension ClientScreen {
        init?(testURL: URL) {
            guard testURL.scheme == "vetro", testURL.host() == "ui-test-screen" else {
                return nil
            }
            self.init(rawValue: testURL.lastPathComponent)
        }
    }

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
            case .workspaceCommandsEmpty: SessionMomentFixture.commandsEmpty
            case .workspaceCommandSent: SessionMomentFixture.commandSent
            case .workspaceShortcutEditor: WorkspaceFixture.shortcutEditor
            case .workspaceMacChoices: MadeOnce { MacSwitchFixture(step: .choices) }
            case .workspaceConnecting: MadeOnce { MacSwitchFixture(step: .connecting) }
            case .workspaceConnectingSlow: MadeOnce { MacSwitchFixture(step: .slow) }
            case .workspaceTabletop: WorkspaceFixture.tabletop
            case .surfaceNotice: WorkspaceFixture.surfaceNotice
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
            case .settingsGeneral: SettingsFixture.general
            case .settingsStart: SettingsFixture.start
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
            case .workspaceIPadKeyboard: IPadWorkspaceFixture.hardwareKeyboard
            case .kitSteps: KitPartsGallery.steps
            case .kitWays: KitPartsGallery.ways
            case .kitMoment: KitPartsGallery.moment
            }
        }
    }
#endif
