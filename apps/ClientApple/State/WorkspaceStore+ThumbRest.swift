import CoreGraphics
import Foundation
import Observation
import QuartzCore

@MainActor
@Observable
final class ThumbRestRuntime {
    struct Delays {
        var ring = Duration.milliseconds(75)
        var rest = Duration.milliseconds(300)
    }

    fileprivate(set) var rings: [CGPoint] = []
    fileprivate(set) var changeCount = 0
    @ObservationIgnored var hasKeyHalves = false
    @ObservationIgnored var delays = Delays()
    @ObservationIgnored fileprivate var engine = ThumbRestEngine()
    @ObservationIgnored fileprivate var timer: Task<Void, Never>?
    @ObservationIgnored fileprivate var showsKeys = false
    @ObservationIgnored fileprivate var before: KeyboardBefore?

    fileprivate struct KeyboardBefore {
        let setup: ScreenSetup
        let setupBeforeHardwareInput: ScreenSetup?
        let follow: KeyboardFollow
    }
}

extension WorkspaceStore {
    var canRestThumbs: Bool {
        thumbRest.hasKeyHalves
            && isWorkspaceFocused
            && inputBlockReason == nil
            && !keyboardFollow.isToolFanOpen
            && !keyboardFollow.isMacKeyDown
            && !keyboardFollow.isKeyboardPulled
            && screenState.pencilSurface == nil
            && pictureTool == nil
            && !screenSetup.hasGamepad
            && trackpadEngine.buttonHold == .none
            && physicalPointerTracker.heldButtons.isEmpty
    }

    func showKeyboard(_ isShown: Bool) {
        guard (shownKeyboard != nil) != isShown else {
            return
        }
        finishPhoneText()
        selectScreenTool(.keyboard)
        speakKeyboard(isShown: isShown)
    }

    func moveKeyboard(isShown: Bool) {
        guard !isPalmOnControls else {
            return
        }
        thumbRest.changeCount += 1
        showKeyboard(isShown)
    }

    func thumbLanded(_ thumb: ThumbRestEngine.Thumb, width: CGFloat) {
        follow(thumbRest.engine.began(thumb, width: width, canRest: canRestThumbs))
    }

    func thumbMoved(id: Int, to point: CGPoint) {
        follow(thumbRest.engine.moved(id: id, to: point))
    }

    func thumbLifted(id: Int) {
        follow(thumbRest.engine.ended(id: id))
    }

    func pinchStarts() {
        follow(thumbRest.engine.otherGestureStarts())
    }

    private var areThumbsStill: Bool {
        trackpadEngine.hasTwoStillFingers || pictureTouchEngine.hasTwoStillFingers
    }

    private func follow(_ step: ThumbRestEngine.Step?) {
        switch step {
        case .start: startRest()
        case .rest: completeRest()
        case .stop: stopRest()
        case .takeBack: takeRestBack()
        case nil: break
        }
    }

    private func startRest() {
        thumbRest.showsKeys = shownKeyboard == nil
        let delays = thumbRest.delays
        thumbRest.timer?.cancel()
        thumbRest.timer = Task { [weak self] in
            try? await Task.sleep(for: delays.ring)
            guard let self, !Task.isCancelled else {
                return
            }
            thumbRest.rings = thumbRest.engine.places
            try? await Task.sleep(for: delays.rest - delays.ring)
            guard !Task.isCancelled else {
                return
            }
            let canRest = canRestThumbs && areThumbsStill
            follow(thumbRest.engine.timePassed(to: CACurrentMediaTime(), canRest: canRest))
        }
    }

    private func completeRest() {
        thumbRest.rings = []
        thumbRest.before = ThumbRestRuntime.KeyboardBefore(
            setup: screenSetup,
            setupBeforeHardwareInput: screenState.setupBeforeHardwareInput,
            follow: keyboardFollow.follow
        )
        trackpadEngine.thumbsRested()
        pictureTouchEngine.thumbsRested()
        moveKeyboard(isShown: thumbRest.showsKeys)
    }

    private func stopRest() {
        thumbRest.timer?.cancel()
        thumbRest.timer = nil
        thumbRest.rings = []
    }

    private func takeRestBack() {
        let now = CACurrentMediaTime()
        trackpadEngine.thumbsMoveOn(at: now)
        pictureTouchEngine.thumbsMoveOn(at: now)
        guard let before = thumbRest.before, screenSetup != before.setup else {
            return
        }
        finishPhoneText()
        applyScreenSetup(before.setup)
        keyboardFollow.follow = before.follow
        keyboardFollow.follow.focusMoved(to: textFocus?.field)
        screenState.setupBeforeHardwareInput = before.setupBeforeHardwareInput
        saveScreenSetup()
    }
}
