import CoreProtocol
import SwiftUI

enum TypingView: Equatable, Sendable {
    case idle
    case typing
    case touchedAfterTyping
}

struct ClientScreenState {
    var setup = ScreenSetup.firstUse(isPad: false)
    var setupHostKey: String?
    var hasHardwareInput = false
    var setupBeforeHardwareInput: ScreenSetup?
    var reportedBlock: InputBlockReason?
    var isBlockNoticeVisible = false
    var typingView = TypingView.idle
    var pictureReturn: Task<Void, Never>?
    var pictureMotion: Task<Void, Never>?
    var isPicturePaused = false
    var isPencilNear = false
    var pictureRegionSize = CGSize(width: 320, height: 200)
}

extension WorkspaceStore {
    private static let pictureMotionSeconds: TimeInterval = 0.25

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
        screenState.pictureReturn = Task { [weak self] in
            try? await Task.sleep(for: .seconds(DirectPictureTouchEngine.secondTapMaxIntervalSeconds))
            guard let self, !Task.isCancelled, screenState.typingView == .touchedAfterTyping else {
                return
            }
            screenState.typingView = .idle
        }
    }

    var isPictureBetweenPlaces: Bool {
        screenState.pictureMotion != nil || screenState.isPicturePaused
    }

    func movePicture(toLift lift: CGFloat, isAnimated: Bool) {
        screenState.pictureMotion?.cancel()
        screenState.pictureMotion = nil
        screenState.isPicturePaused = false
        let first = cursorState.pictureLift
        guard isAnimated, first != lift else {
            cursorState.movePicture(toLift: lift)
            return
        }
        let start = CACurrentMediaTime()
        screenState.pictureMotion = Task { [weak self] in
            while let self, !Task.isCancelled {
                let progress = min((CACurrentMediaTime() - start) / Self.pictureMotionSeconds, 1)
                cursorState.movePicture(toLift: first + (lift - first) * UnitCurve.easeOut.value(at: progress))
                guard progress < 1 else {
                    screenState.pictureMotion = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    func pausePictureMotion() {
        guard let motion = screenState.pictureMotion else {
            return
        }
        motion.cancel()
        screenState.pictureMotion = nil
        screenState.isPicturePaused = true
    }

    func pictureRegionChanged(to size: CGSize) {
        screenState.pictureRegionSize = size
    }

    func makeTouchID() -> Int {
        lastTouchID += 1
        return lastTouchID
    }

    func selectScreenTool(_ tool: ScreenTool) {
        screenState.setupBeforeHardwareInput = nil
        applyScreenSetup(screenSetup.selecting(tool))
        if let hostKey = activeConnectedHostPublicKeyHex {
            ScreenSetupPreference.save(screenSetup, hostKey: hostKey, to: productivityConfig.toolbarDefaults)
        }
    }

    func restoreScreenSetup(isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad) {
        screenState.typingView = .idle
        let hostKey = activeConnectedHostPublicKeyHex
        guard hostKey == nil || hostKey != screenState.setupHostKey else {
            return
        }
        screenState.setupHostKey = hostKey
        let saved = hostKey.flatMap {
            ScreenSetupPreference.load(hostKey: $0, from: productivityConfig.toolbarDefaults)
        }
        let setup = saved ?? .firstUse(isPad: isPad)
        if screenState.hasHardwareInput {
            screenState.setupBeforeHardwareInput = setup
            applyScreenSetup(setup.forHardwareInput)
        } else {
            applyScreenSetup(setup)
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
        if !next.isKeyboardShown {
            setMouseButtonFromKey(isDown: false)
        }
        guard previous.model != next.model || previous.view != next.view else {
            return
        }
        releaseHeldTouches()
    }

    private func releaseHeldTouches() {
        cancelScrollMomentum(emitEndedIfDispatched: true)
        let picture = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(picture, scrollSource: .directPicture)
        let trackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(trackpad, scrollSource: .trackpad)
    }
}
