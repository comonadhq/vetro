import CoreProtocol
import SwiftUI

enum TypingView: Equatable, Sendable {
    case idle
    case typing
    case touchedAfterTyping
}

struct ClientScreenState {
    var setup = ScreenSetup.firstUse(isPad: false)
    var shownHostKey: String?
    var searchedFunction: VetroFunction?
    var hasHardwareInput = false
    var hasHardwareKeyboard = false
    var setupBeforeHardwareInput: ScreenSetup?
    var setupBeforeTabletop: ScreenSetup?
    var reportedBlock: InputBlockReason?
    var isBlockNoticeVisible = false
    var fieldLeave = ClientFieldLeave()
    var handoff = MacHandoff()
    var macPrompt: MacPrompt?
    var isAskOnMac: Bool?
    var passwordPromptNoticeID: UUID?
    var isMacPromptNoticeVisible = false
    var macPromptCount = 0
    var voice = MessageVoice()
    var blockCount = 0
    var typingView = TypingView.idle
    var pictureReturn: Task<Void, Never>?
    var pictureReturnDelay = Duration.seconds(DirectPictureTouchEngine.secondTapMaxIntervalSeconds)
    var pictureMotion: Task<Void, Never>?
    var pictureMotionSeconds: TimeInterval = 0.25
    var pictureTarget: CGFloat?
    var pencilSurface: TouchSurface?
    var hasDeviceTouch = false
    var pictureRegionSize = CGSize(width: 320, height: 200)
    var typedAt: CGPoint?
    var phoneKeyboardHeights: [Bool: CGFloat] = [:]
    var composition = ""
    var isManualPasswordInputOpen = false
    var passwordInputContentKind: PasswordInputContentKind = .password
    var passwordSentCount = 0
    var isAutomaticKeyboardOn = true
    var trackingSpeed = TrackingSpeed.standard
    var isSpeedCardOpen = false
    var isLeftHanded = false
    var keyFeedback = KeyFeedback.systemClick
    var topRow: CGFloat = 0
    var settledZoom: CGFloat = 1
    var waitingHardwareInput: Bool?
}

extension WorkspaceStore {
    var screenSetup: ScreenSetup {
        screenState.setup
    }

    var shownPictureSize: CGSize {
        PredictedCursorState.fittedVideoRect(
            videoSize: videoRenderer.videoSize,
            in: screenState.pictureRegionSize
        ).size
    }

    func pictureTouched() {
        cursorState.pointerMover = .picture
        screenState.pictureReturn?.cancel()
        if screenState.typingView == .typing {
            screenState.typingView = .touchedAfterTyping
        }
    }

    func pictureTouchEnded() {
        screenState.pictureReturn?.cancel()
        guard screenState.typingView == .touchedAfterTyping, !isPhoneKeyboardOpen else {
            return
        }
        let delay = screenState.pictureReturnDelay
        screenState.pictureReturn = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, screenState.typingView == .touchedAfterTyping else {
                return
            }
            screenState.typingView = .idle
        }
    }

    var isPictureHeld: Bool {
        screenState.pencilSurface == .picture || screenState.hasDeviceTouch
            || !pictureTouchEngine.activeTouches.isEmpty
            || !physicalPointerTracker.heldButtons.isEmpty
    }

    var isPicturePaused: Bool {
        screenState.pictureTarget != nil && screenState.pictureMotion == nil
    }

    func keepPointer(
        in band: ClosedRange<CGFloat>?,
        videoSize: CGSize,
        containerSize: CGSize,
        hasOnlyMoved: Bool,
        isAnimated: Bool
    ) {
        let anchor = pictureAnchor
        if let anchor {
            cursorState.show(anchor)
        }
        var settled = cursorState
        if hasOnlyMoved, let target = screenState.pictureTarget {
            settled.movePicture(toLift: target)
        }
        let lift = settled.lift(
            keepingPointerIn: band,
            videoSize: videoSize,
            containerSize: containerSize,
            startsFresh: !hasOnlyMoved,
            anchor: anchor
        )
        if hasOnlyMoved, screenState.pictureMotion != nil {
            screenState.pictureTarget = lift
        } else {
            movePicture(toLift: lift, isAnimated: isAnimated)
        }
    }

    private func movePicture(toLift lift: CGFloat, isAnimated: Bool) {
        screenState.pictureMotion?.cancel()
        screenState.pictureMotion = nil
        let first = cursorState.pictureLift
        guard isAnimated, first != lift else {
            screenState.pictureTarget = nil
            cursorState.movePicture(toLift: lift)
            return
        }
        screenState.pictureTarget = lift
        let start = CACurrentMediaTime()
        screenState.pictureMotion = Task { [weak self] in
            while let self, !Task.isCancelled, let target = screenState.pictureTarget {
                let progress = (CACurrentMediaTime() - start) / screenState.pictureMotionSeconds
                guard progress < 1 else {
                    movePicture(toLift: target, isAnimated: false)
                    return
                }
                cursorState.movePicture(toLift: first + (target - first) * UnitCurve.easeOut.value(at: progress))
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    func pausePictureMotion() {
        screenState.pictureMotion?.cancel()
        screenState.pictureMotion = nil
    }

    func pictureRegionChanged(to size: CGSize) {
        screenState.pictureRegionSize = size
    }

    func makeTouchID() -> Int {
        lastTouchID += 1
        return lastTouchID
    }

    func selectScreenTool(_ tool: ScreenTool) {
        if screenSetup.hasGamepad, asksForTheDropFirst() {
            return
        }
        let next = nextScreenSetup(for: tool)
        applyScreenSetup(next)
        if tool == .split {
            screenState.setupBeforeTabletop = nil
        } else if tool == .keyboard {
            screenState.setupBeforeTabletop?.isKeyboardShown = next.isKeyboardShown
        } else {
            screenState.setupBeforeTabletop?.model = next.model
        }
        if tool == .keyboard {
            keyboardFollow.follow.personChangedKeyboard(isShown: screenSetup.isKeyboardShown)
        }
        if tool.changesTheScreen {
            screenState.setupBeforeHardwareInput = nil
        } else if let previous = screenState.setupBeforeHardwareInput {
            screenState.setupBeforeHardwareInput = previous.selecting(tool)
        }
        saveScreenSetup()
    }

    private func nextScreenSetup(for tool: ScreenTool) -> ScreenSetup {
        guard tool == .keyboard, screenState.hasHardwareKeyboard, screenSetup.keyboard == .phone else {
            return screenSetup.selecting(tool)
        }
        var next = screenSetup.selecting(tool)
        (next.keyboard, next.isKeyboardShown) = (.mac, true)
        return next
    }

    func swapKeyboard(to keyboard: KeyboardKind) {
        guard !isPalmOnControls else {
            return
        }
        var next = screenSetup
        next.keyboard = keyboard
        applyScreenSetup(next)
        screenState.setupBeforeHardwareInput?.keyboard = keyboard
        screenState.setupBeforeTabletop?.keyboard = keyboard
        saveScreenSetup()
    }

    func saveScreenSetup() {
        guard let hostKey = activeConnectedHostPublicKeyHex else {
            return
        }
        ScreenSetupPreference.save(
            screenState.setupBeforeTabletop ?? screenState.setupBeforeHardwareInput ?? chosenScreenSetup,
            hostKey: hostKey,
            to: productivityConfig.toolbarDefaults
        )
    }

    private var chosenScreenSetup: ScreenSetup {
        var chosen = screenSetup
        chosen.isKeyboardShown = chosen.isKeyboardShown && !keyboardFollow.follow.isOpenByItself
        return chosen
    }

    func noteTyping() {
        trackpadEngine.keyTyped()
        showTextCursor()
    }

    func showTextCursor() {
        if screenState.typingView != .typing {
            screenState.typingView = .typing
        }
        if screenState.typedAt != cursorState.normalizedPosition {
            screenState.typedAt = cursorState.normalizedPosition
        }
    }

    func hardwareChanged(hasInput: Bool, hasKeyboard: Bool, isPad: Bool) {
        hardwareKeyboardChanged(isConnected: hasKeyboard)
        hardwareInputChanged(isConnected: isPad ? hasInput : hasKeyboard)
    }

    func hardwareKeyboardChanged(isConnected: Bool) {
        if screenState.hasHardwareKeyboard != isConnected {
            finishPhoneText()
            screenState.hasHardwareKeyboard = isConnected
            settleKeyboard()
        }
    }

    func settleWaitingHardwareInput() {
        guard screenState.waitingHardwareInput != nil else {
            return
        }
        Task {
            if let isConnected = screenState.waitingHardwareInput {
                hardwareInputChanged(isConnected: isConnected)
            }
        }
    }

    func hardwareInputChanged(isConnected: Bool) {
        screenState.waitingHardwareInput = dragLock == .locked ? isConnected : nil
        guard dragLock != .locked, isConnected != screenState.hasHardwareInput else {
            return
        }
        screenState.hasHardwareInput = isConnected
        if isConnected {
            setTabletopDeck(false)
            screenState.setupBeforeHardwareInput = chosenScreenSetup
            applyScreenSetup(screenSetup.forHardwareInput)
        } else if let previous = screenState.setupBeforeHardwareInput {
            screenState.setupBeforeHardwareInput = nil
            applyScreenSetup(previous)
            settleKeyboard()
        }
    }

    func applyScreenSetup(_ next: ScreenSetup) {
        let previous = screenSetup
        guard previous != next else {
            return
        }
        let startsGamepad = next.hasGamepad && !previous.hasGamepad
        let closesKeyboard = !next.isKeyboardShown || previous.keyboard != next.keyboard || startsGamepad
        if closesKeyboard {
            finishPhoneText()
            if !next.isKeyboardShown || startsGamepad {
                closeManualPasswordInput()
            }
        }
        screenState.setup = next
        endPracticeIfFinished()
        if closesKeyboard {
            setMouseButtonFromKey(isDown: false)
        }
        guard previous.model != next.model || previous.view != next.view || previous.hasGamepad != next.hasGamepad
        else {
            return
        }
        releaseHeldTouches()
        if next.hasGamepad != previous.hasGamepad {
            stopMovingGamepad()
        }
        if startsGamepad {
            startGamepad()
        } else if previous.hasGamepad, !next.hasGamepad {
            settleKeyboard()
        }
        guard previous.model != next.model else {
            return
        }
        cursorState.forgetTrackpad()
        sendMacCursorChoice()
    }

    func sendMacCursorChoice() {
        guard negotiatedProtocolFeatures?.contains(.macCursorChoice) == true,
              let transport = activeTransport,
              let payload = try? ControlMessage.setMacCursorShown(screenSetup.model == .pointer).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        enqueueOrderedFrames([.control(frame, onResult: nil)], transport: transport, token: activeSessionToken)
    }

    func releaseHeldTouches() {
        liftDeviceTouches()
        productivity.deviceTouches.owners.drop([.picture, .trackpad])
        cancelScrollMomentum(emitEndedIfDispatched: true)
        let picture = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(picture, scrollSource: .directPicture)
        let trackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(trackpad, scrollSource: .trackpad)
    }
}

extension WorkspaceStore {
    func tabletopDeck(for snapshot: FoldGeometrySnapshot) -> Bool? {
        guard dragLock != .locked else { return nil }
        return snapshot.opensTabletopDeck && !screenState.hasHardwareInput && !screenSetup.hasGamepad
    }

    func setTabletopDeck(_ open: Bool) {
        if open {
            guard screenState.setupBeforeTabletop == nil, !screenState.hasHardwareInput,
                  !screenSetup.hasGamepad, dragLock != .locked else { return }
            screenState.setupBeforeTabletop = chosenScreenSetup
            applyScreenSetup(ScreenSetup(model: screenSetup.model, view: .split, isKeyboardShown: true))
        } else if let prior = screenState.setupBeforeTabletop {
            screenState.setupBeforeTabletop = nil
            applyScreenSetup(prior)
            settleKeyboard()
        }
    }
}
