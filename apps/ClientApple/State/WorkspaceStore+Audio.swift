import CoreProtocol
import Foundation
import Observation

struct ClientProductivityConfiguration: @unchecked Sendable {
    let audioLeaseInterval: Duration
    let audioClock: any Clock<Duration>
    let fileDropCreditTimeout: Duration
    let fileDropClock: any Clock<Duration>
    let audioDefaults: UserDefaults?
    let clipboardDefaults: UserDefaults?
    let gestureGuideDefaults: UserDefaults?
    let toolbarDefaults: UserDefaults?
    let dictationBackend: (any OnDeviceDictationBackend)?
    let dictationLocale: Locale
    let pasteboard: (any ClientPasteboardAccessing)?
    let menuTypingPause: Duration
    let menuAnswerLimit: Duration
    let windowAnswerLimit: Duration
    let windowArrangeLimit: Duration
    let cleanupAnswerLimit: Duration
    let cleanupLifetime: Duration
    let quitAnswerLimit: Duration
    let displaySettleTime: Duration
    let voiceClock: any Clock<Duration>
    let callMicrophone: CallMicrophone

    init(
        audioLeaseInterval: Duration = .milliseconds(1500),
        audioClock: any Clock<Duration> = ContinuousClock(),
        fileDropCreditTimeout: Duration = .seconds(15),
        fileDropClock: any Clock<Duration> = ContinuousClock(),
        audioDefaults: UserDefaults? = nil,
        clipboardDefaults: UserDefaults? = nil,
        gestureGuideDefaults: UserDefaults? = nil,
        toolbarDefaults: UserDefaults? = nil,
        dictationBackend: (any OnDeviceDictationBackend)? = nil,
        dictationLocale: Locale = .current,
        pasteboard: (any ClientPasteboardAccessing)? = nil,
        menuTypingPause: Duration = .milliseconds(150),
        menuAnswerLimit: Duration = .seconds(3),
        windowAnswerLimit: Duration = .seconds(5),
        windowArrangeLimit: Duration = .seconds(10),
        cleanupAnswerLimit: Duration = .seconds(70),
        cleanupLifetime: Duration = .seconds(10 * 60),
        quitAnswerLimit: Duration = .seconds(15),
        displaySettleTime: Duration = .milliseconds(300),
        voiceClock: any Clock<Duration> = ContinuousClock(),
        callMicrophone: CallMicrophone = CallMicrophone()
    ) {
        self.audioLeaseInterval = audioLeaseInterval
        self.audioClock = audioClock
        self.fileDropCreditTimeout = fileDropCreditTimeout
        self.fileDropClock = fileDropClock
        self.audioDefaults = audioDefaults
        self.clipboardDefaults = clipboardDefaults ?? audioDefaults
        self.gestureGuideDefaults = gestureGuideDefaults ?? audioDefaults
        self.toolbarDefaults = toolbarDefaults ?? audioDefaults
        self.dictationBackend = dictationBackend
        self.dictationLocale = dictationLocale
        self.pasteboard = pasteboard
        self.menuTypingPause = menuTypingPause
        self.menuAnswerLimit = menuAnswerLimit
        self.windowAnswerLimit = windowAnswerLimit
        self.windowArrangeLimit = windowArrangeLimit
        self.cleanupAnswerLimit = cleanupAnswerLimit
        self.cleanupLifetime = cleanupLifetime
        self.quitAnswerLimit = quitAnswerLimit
        self.displaySettleTime = displaySettleTime
        self.voiceClock = voiceClock
        self.callMicrophone = callMicrophone
    }
}

enum ClientFileTransferMenuMode: Equatable, Sendable {
    case send
    case cancelEnabled
    case cancelDisabled

    init(progress: ClientFileTransferProgress) {
        if progress.isActive {
            self = progress.canCancel ? .cancelEnabled : .cancelDisabled
        } else {
            self = .send
        }
    }
}

@MainActor
@Observable
final class ClientProductivityState {
    var isAudioEnabled = false
    var hostAudioState: AudioStreamState = .silent(.notRequested)
    @ObservationIgnored var audioToggleEpoch: UInt64 = 0
    @ObservationIgnored var audioLeaseEpoch: UInt64 = 0
    @ObservationIgnored var audioLeaseTask: Task<Void, Never>?
    var fileTransferProgress: ClientFileTransferProgress = .idle {
        didSet {
            let nextMode = ClientFileTransferMenuMode(progress: fileTransferProgress)
            if fileTransferMenuMode != nextMode {
                fileTransferMenuMode = nextMode
            }
        }
    }

    private(set) var fileTransferMenuMode: ClientFileTransferMenuMode = .send
    var fileTransferMac: PairedHostRecord?
    var isClipboardSyncEnabled = false
    @ObservationIgnored var clipboardSyncGeneration: UInt64 = 0
    @ObservationIgnored var activeClipboardSyncGeneration: UInt64 = 0
    @ObservationIgnored var lastAppliedHostClipboardRevision: UInt64 = 0
    var droppedHostClipboardCount = 0
    var clipboardPushStatus: ClientClipboardPushStatus = .idle { didSet { clipboardNoticeCount += 1 } }
    private(set) var clipboardNoticeCount = 0
    var hostClipboardNotice: LocalizedStringResource? { didSet { hostClipboardNoticeCount += 1 } }
    private(set) var hostClipboardNoticeCount = 0
    @ObservationIgnored var incomingImage = IncomingClipboardImage()
    var photos = ClientPhotoQueue()
    @ObservationIgnored var photoLoad: FileLoad?
    @ObservationIgnored var photoItems: [ClientPhotoQueue.Row.ID: any ClientPhotoItem] = [:]
    @ObservationIgnored var photoWork: Task<Void, Never>?
    @ObservationIgnored var echo = ConnectionEcho()
    let transferFolder = WorkspaceStore.transferFolders.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    var isClipboardImageOnItsWay = false
    @ObservationIgnored var clipboardHandoffGeneration: UInt64 = 0
    @ObservationIgnored var phoneCopyCount = 0
    @ObservationIgnored var sentCopyCount = 0
    var frontmostAppBundleID: FrontmostAppBundleID?
    @ObservationIgnored var hasFrontmostAppReport = false
    var activeShortcutPreset: ShortcutPreset = .universal
    var isShortcutBarVisible = true
    var fitOffer = FitOfferMemory()
    var devices = ClientDevices()
    @ObservationIgnored var deviceTouches = DeviceTouches()
    @ObservationIgnored let gamepadLook = GamepadLook()
    var menus = ClientMenuState()
    var shortcutKeys = ShortcutBarKeys()
    @ObservationIgnored var shortcutKeysHost: String?
    var shortcutEditor: ShortcutEditorState?
    var returnMac: PairedHostRecord?
    @ObservationIgnored var droppedVisit: DroppedVisit?
    @ObservationIgnored var menuSearchTask: Task<Void, Never>?
    var windows = ClientWindowsState()
    @ObservationIgnored var windowListTask: Task<Void, Never>?
    @ObservationIgnored var windowArrangeTask: Task<Void, Never>?
    var dictationState: ClientDictationState = .idle {
        didSet {
            let nextActive = dictationState.isActive
            if isDictationActive != nextActive {
                isDictationActive = nextActive
            }
        }
    }

    private(set) var isDictationActive = false
    #if VETRO_WORD_LINE
        let lentMicrophone = LentMicrophone()
    #endif
    var isAskingForMicrophone = false
    var isMicrophoneQuestionOpen = false
    @ObservationIgnored var dictationEnd: DictationCancellationReason?
    @ObservationIgnored var dictationQuiet: Task<Void, Never>?
    @ObservationIgnored var hasDictatedWords = false
    @ObservationIgnored var dictationEpoch: UInt64 = 0
    @ObservationIgnored var activeDictationSession: (any DictationTranscribingSession)?
    @ObservationIgnored var dictationStartTask: Task<Void, Never>?
    @ObservationIgnored var dictationTask: Task<Void, Never>?
    var dictationRestart: Task<Void, Never>?
    @ObservationIgnored var lastDictatedCharacter: Character?
    @ObservationIgnored var dictationJoinsNextText = false
    var dictationLanguages = DictationLanguages()
    var dictationCatalog: DictationCatalog?
    var dictationDownload: DictationDownload?
    @ObservationIgnored var dictationDownloadTask: Task<Void, Never>?
    @ObservationIgnored var dictationDownloadID: UUID?
    var isDictationSheetOpen = false
    var isSleepConfirmationPresented = false
    @ObservationIgnored var pendingPowerActionRequestID: UUID?
    @ObservationIgnored var pendingSleepRequestID: UUID?
    var lastPowerActionNotice: LocalizedStringResource? { didSet { powerNoticeCount += 1 } }
    private(set) var powerNoticeCount = 0
    @ObservationIgnored var failedQuickAction: FailedQuickAction?
    var isPowerActionDone = false
    @ObservationIgnored var suppressAutoFailoverForSleepToken: UUID?
    var isResourceSheetPresented = false
    @ObservationIgnored var isResourceWatchActive = false
    @ObservationIgnored var hasResourceSample = false
    var latestResourceSnapshot: HostResourceSnapshot?
    @ObservationIgnored var careGeneration: UInt64 = 0
    var care = ClientCareState()
    var cleanup = ClientCleanupState()
    @ObservationIgnored var cleanupWatch: Task<Void, Never>?
    @ObservationIgnored var requestedCleanupHostID: UUID?
    @ObservationIgnored var statusRefreshes: [UUID: Task<Void, Never>] = [:]
    var openApps = ClientOpenAppsState()
    var hostUpdate = ClientHostUpdateState()

    static let shortcutBarKey = "uk.co.comonad.vetro.client.shortcutBarVisible"

    init() {}

    init(from config: ClientProductivityConfiguration) {
        isAudioEnabled = config.audioDefaults?.bool(forKey: ClientAudioPreference.storageKey) ?? false
        isClipboardSyncEnabled = config.clipboardDefaults?.bool(
            forKey: ClientClipboardPreference.storageKey
        ) ?? false
        isShortcutBarVisible = config.toolbarDefaults?.object(forKey: Self.shortcutBarKey) as? Bool ?? true
        dictationLanguages = DictationLanguages.load(from: config.toolbarDefaults)
        fitOffer = FitOfferMemory.load(from: config.toolbarDefaults)
        devices.pictureTool = PictureToolPreference.load(from: config.toolbarDefaults)
    }
}

private func sleepClientAudioLease<C: Clock>(on clock: C, duration: Duration) async throws
    where C.Duration == Duration {
    try await clock.sleep(for: duration)
}

extension WorkspaceStore {
    var isAudioEnabled: Bool {
        productivity.isAudioEnabled
    }

    var hostAudioState: AudioStreamState {
        productivity.hostAudioState
    }

    var fileTransferProgress: ClientFileTransferProgress {
        productivity.fileTransferProgress
    }

    var fileTransferMenuMode: ClientFileTransferMenuMode {
        productivity.fileTransferMenuMode
    }

    var currentAudioPolicy: ClientAudioPolicy {
        ClientAudioPolicy(
            isAudioEnabled: productivity.isAudioEnabled,
            isOnScreen: faceIDLockController.sceneState != .background,
            isPrivacyLocked: faceIDLockController.shouldBlockVideoFrames,
            isConnected: connectionState.isConnected
        )
    }

    private var activityForTheMac: ClientActivity {
        currentAudioPolicy.shouldPlayAudio ? .foreground : currentClipboardPolicy.effectiveActivity
    }

    func setAudioEnabled(_ enabled: Bool) async {
        productivity.audioToggleEpoch &+= 1
        let toggleEpoch = productivity.audioToggleEpoch
        let sessionToken = activeSessionToken
        productivity.isAudioEnabled = enabled
        productivityConfig.audioDefaults?.set(enabled, forKey: ClientAudioPreference.storageKey)
        let policy = currentAudioPolicy
        audioController.setPlaybackAllowed(policy.shouldPlayAudio)
        if !policy.shouldPlayAudio {
            stopAudioLeaseRenewal()
            await activeTransport?.flushInboundAudio()
        }
        guard productivity.audioToggleEpoch == toggleEpoch,
              activeSessionToken == sessionToken,
              connectionState.isConnected
        else {
            return
        }
        let latestPolicy = currentAudioPolicy
        if latestPolicy.shouldPlayAudio {
            await sendControlMessage(.clientActivity(.foreground))
            guard productivity.audioToggleEpoch == toggleEpoch,
                  activeSessionToken == sessionToken,
                  connectionState.isConnected,
                  currentAudioPolicy.shouldPlayAudio
            else {
                return
            }
            await sendControlMessage(.setAudioEnabled(true))
            if productivity.audioToggleEpoch == toggleEpoch, activeSessionToken == sessionToken {
                startAudioLeaseRenewalIfNeeded()
            }
        } else {
            await sendControlMessage(.setAudioEnabled(enabled))
        }
    }

    func handleIncomingAudioPacket(_ packet: AudioFramePacket) {
        guard currentAudioPolicy.shouldPlayAudio else {
            audioController.setPlaybackAllowed(false)
            audioController.receive(packet)
            return
        }
        audioController.receive(packet)
    }

    func handleIncomingAudioState(_ state: AudioStreamState) {
        productivity.hostAudioState = state
        if case .silent = state {
            audioController.setPlaybackAllowed(false)
            audioController.setPlaybackAllowed(currentAudioPolicy.shouldPlayAudio)
        }
    }

    func syncAudioLifecycleSynchronously() -> Task<Void, Never>? {
        let policy = currentAudioPolicy
        pauseMicrophoneIfHidden()
        audioController.setPlaybackAllowed(policy.shouldPlayAudio)
        if !policy.shouldPlayAudio {
            stopAudioLeaseRenewal()
        }
        let clipboardPause = stopWhatNeedsAnActivePhone(keepsSound: policy.shouldPlayAudio)
        guard connectionState.isConnected, let transport = activeTransport else {
            return nil
        }
        let shouldRenew = policy.shouldPlayAudio
        var entries = [.clientActivity(activityForTheMac), clipboardPause].compactMap(\.self)
            .compactMap(makeControlEntry)
        if currentClipboardPolicy.effectiveActivity == .foreground,
           productivity.isClipboardSyncEnabled,
           productivity.activeClipboardSyncGeneration == 0 {
            let generation = nextClipboardSyncGeneration(activate: true)
            if let entry = makeClipboardEnableEntry(generation: generation) {
                entries.append(entry)
            }
        }
        let token = activeSessionToken
        let sendTask = enqueueOrderedFrames(entries, transport: transport, token: token)
        return Task { @MainActor [weak self] in
            if !shouldRenew {
                await transport.flushInboundAudio()
            }
            await sendTask?.value
            guard let self, self.activeSessionToken == token, self.connectionState.isConnected else {
                return
            }
            if shouldRenew, self.currentAudioPolicy.shouldPlayAudio {
                self.startAudioLeaseRenewalIfNeeded()
            }
        }
    }

    private func stopWhatNeedsAnActivePhone(keepsSound: Bool) -> ControlMessage? {
        let hasClipboard = productivity.activeClipboardSyncGeneration != 0
        if faceIDLockController.shouldBlockVideoFrames {
            cancelDictationSynchronously(reason: .privacyLocked)
            if isDictationQuestionOpen {
                dismissDictationDownload()
            }
            clearClipboardPush()
            productivity.activeClipboardSyncGeneration = 0
        } else if !isSceneActive {
            if !isAskingForMicrophone {
                cancelDictationSynchronously(reason: .backgrounded)
            }
            productivity.activeClipboardSyncGeneration = 0
            if keepsSound, hasClipboard {
                return .setClipboardSync(enabled: false, generation: nextClipboardSyncGeneration(activate: false))
            }
        }
        return nil
    }

    private func makeControlEntry(_ message: ControlMessage) -> OutboundFrameEntry? {
        guard let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return nil
        }
        return .control(frame, onResult: nil)
    }

    func sendInitialProductivityStateOnWelcome() async {
        sendMacCursorChoice()
        let sessionToken = activeSessionToken
        let policy = currentAudioPolicy
        audioController.setPlaybackAllowed(policy.shouldPlayAudio)
        await sendControlMessage(.clientActivity(activityForTheMac))
        guard activeSessionToken == sessionToken, connectionState.isConnected else {
            return
        }
        if productivity.isAudioEnabled {
            await sendControlMessage(.setAudioEnabled(true))
        }
        guard activeSessionToken == sessionToken, connectionState.isConnected else {
            return
        }
        if productivity.isClipboardSyncEnabled,
           currentClipboardPolicy.effectiveActivity == .foreground,
           productivity.activeClipboardSyncGeneration == 0 {
            let generation = nextClipboardSyncGeneration(activate: true)
            await sendClipboardEnableControl(generation: generation)
        }
        guard activeSessionToken == sessionToken, connectionState.isConnected else {
            return
        }
        if currentAudioPolicy.shouldPlayAudio {
            startAudioLeaseRenewalIfNeeded()
        }
    }

    func resetClientProductivitySynchronouslyForSessionEnd() {
        stopAudioLeaseRenewal()
        audioController.resetForSessionEnd()
        cancelDictationSynchronously(reason: .disconnected)
        productivity.hostAudioState = .silent(.notRequested)
        productivity.clipboardSyncGeneration = 0
        productivity.activeClipboardSyncGeneration = 0
        productivity.lastAppliedHostClipboardRevision = 0
        productivity.clipboardPushStatus = .idle
        endClipboardImagesWithSession()
        endPhotosWithSession()
        productivity.frontmostAppBundleID = nil
        productivity.hasFrontmostAppReport = false
        productivity.devices.simulator = .notInFront
        endGamepadForSessionEnd()
        forgetPencilOffer()
        endMicrophoneForSessionEnd()
        productivity.activeShortcutPreset = .universal
        productivity.isSleepConfirmationPresented = false
        productivity.pendingPowerActionRequestID = nil
        productivity.pendingSleepRequestID = nil
        productivity.lastPowerActionNotice = nil
        productivity.suppressAutoFailoverForSleepToken = nil
        productivity.isResourceSheetPresented = false
        productivity.isResourceWatchActive = false
        productivity.latestResourceSnapshot = nil
        clearMenuState()
        clearCareStateForLockOrPolicy()
        forgetCleanup()
        forgetOpenApps()
        clearHostUpdateStateForLockOrPolicy()
    }

    func cancelClientFileDropForSessionEnd(expectedSessionToken: UUID) async {
        await fileDropSender.cancel(failure: .disconnected, sendBulk: nil)
        guard activeSessionToken == expectedSessionToken else {
            return
        }
        if case let .verifying(_, fileName) = productivity.fileTransferProgress {
            productivity.fileTransferProgress = .unconfirmed(fileName: fileName)
        } else if let name = productivity.fileTransferProgress.fileName, productivity.fileTransferProgress.isActive {
            let isPhoto = productivity.photos.releaseProgress()
            productivity.fileTransferProgress = isPhoto ? .idle : .failed(fileName: name, failure: .disconnected)
        }
    }

    func startAudioLeaseRenewalIfNeeded() {
        guard currentAudioPolicy.shouldPlayAudio else {
            stopAudioLeaseRenewal()
            return
        }
        stopAudioLeaseRenewal()
        productivity.audioLeaseEpoch &+= 1
        let expectedEpoch = productivity.audioLeaseEpoch
        let token = activeSessionToken
        let interval = productivityConfig.audioLeaseInterval
        let leaseClock = productivityConfig.audioClock
        productivity.audioLeaseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleepClientAudioLease(on: leaseClock, duration: interval)
                } catch {
                    return
                }
                guard let self,
                      !Task.isCancelled,
                      self.productivity.audioLeaseEpoch == expectedEpoch,
                      self.activeSessionToken == token,
                      self.currentAudioPolicy.shouldPlayAudio
                else {
                    return
                }
                await self.sendControlMessage(.clientActivity(.foreground))
            }
        }
    }

    func stopAudioLeaseRenewal() {
        productivity.audioLeaseEpoch &+= 1
        productivity.audioLeaseTask?.cancel()
        productivity.audioLeaseTask = nil
    }
}
