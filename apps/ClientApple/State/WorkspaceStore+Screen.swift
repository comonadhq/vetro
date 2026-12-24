import CoreProtocol
import SwiftUI

enum TypingView: Equatable, Sendable {
    case idle
    case typing
    case touchedAfterTyping
}

struct ClientScreenState {
    var setup = ScreenSetup.firstUse(isPad: false)
    var hasHardwareInput = false
    var hasHardwareKeyboard = false
    var setupBeforeHardwareInput: ScreenSetup?
    var reportedBlock: InputBlockReason?
    var isBlockNoticeVisible = false
    var blockCount = 0
    var typingView = TypingView.idle
    var pictureReturn: Task<Void, Never>?
    var pictureReturnDelay = Duration.seconds(DirectPictureTouchEngine.secondTapMaxIntervalSeconds)
    var pictureMotion: Task<Void, Never>?
    var pictureMotionSeconds: TimeInterval = 0.25
    var pictureTarget: CGFloat?
    var isPencilNear = false
    var pictureRegionSize = CGSize(width: 320, height: 200)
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
        guard screenState.typingView == .touchedAfterTyping else {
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
        screenState.isPencilNear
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
        var settled = cursorState
        if hasOnlyMoved, let target = screenState.pictureTarget {
            settled.movePicture(toLift: target)
        }
        let lift = settled.lift(
            keepingPointerIn: band,
            videoSize: videoSize,
            containerSize: containerSize,
            startsFresh: !hasOnlyMoved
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
        var lastUsed = screenSetup.selecting(tool)
        applyScreenSetup(lastUsed)
        if tool.changesTheScreen {
            screenState.setupBeforeHardwareInput = nil
        } else if let previous = screenState.setupBeforeHardwareInput {
            lastUsed = previous.selecting(tool)
            screenState.setupBeforeHardwareInput = lastUsed
        }
        if let hostKey = activeConnectedHostPublicKeyHex {
            ScreenSetupPreference.save(lastUsed, hostKey: hostKey, to: productivityConfig.toolbarDefaults)
        }
    }

    func hardwareChanged(hasInput: Bool, hasKeyboard: Bool, isPad: Bool) {
        hardwareKeyboardChanged(isConnected: hasKeyboard)
        hardwareInputChanged(isConnected: isPad ? hasInput : hasKeyboard)
    }

    func hardwareKeyboardChanged(isConnected: Bool) {
        if screenState.hasHardwareKeyboard != isConnected {
            screenState.hasHardwareKeyboard = isConnected
        }
    }

    func hardwareInputChanged(isConnected: Bool) {
        guard isConnected != screenState.hasHardwareInput else {
            return
        }
        screenState.hasHardwareInput = isConnected
        if isConnected {
            screenState.setupBeforeHardwareInput = screenSetup
            applyScreenSetup(screenSetup.forHardwareInput)
        } else if let previous = screenState.setupBeforeHardwareInput {
            screenState.setupBeforeHardwareInput = nil
            applyScreenSetup(previous)
        }
    }

    func applyScreenSetup(_ next: ScreenSetup) {
        let previous = screenSetup
        guard previous != next else {
            return
        }
        screenState.setup = next
        endPracticeIfFinished()
        if !next.isKeyboardShown {
            setMouseButtonFromKey(isDown: false)
        }
        guard previous.model != next.model || previous.view != next.view else {
            return
        }
        releaseHeldTouches()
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

    private func releaseHeldTouches() {
        cancelScrollMomentum(emitEndedIfDispatched: true)
        let picture = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(picture, scrollSource: .directPicture)
        let trackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(trackpad, scrollSource: .trackpad)
    }
}
