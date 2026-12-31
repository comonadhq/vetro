import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI

struct KeyboardFollowRuntime {
    var follow = KeyboardFollow()
    var delays = Delays()
    var settling: Task<Void, Never>?
    var isWaiting = false
    var isMacKeyDown = false
    var isToolFanOpen = false
    var isKeyboardPulled = false
    var wasHandBusy = false
    var hasFirstReport = false
    var earliestStep: ContinuousClock.Instant?
    var lastTouch: ContinuousClock.Instant?

    struct Delays {
        var close = Duration.milliseconds(300)
        var afterLift = Duration.milliseconds(250)
        var secondTap = Duration.seconds(DirectPictureTouchEngine.secondTapMaxIntervalSeconds)
    }
}

enum AutomaticKeyboardPreference {
    static let storageKey = "uk.co.comonad.vetro.client.automaticKeyboard"

    static func load(from defaults: UserDefaults?) -> Bool {
        defaults?.object(forKey: storageKey) as? Bool ?? true
    }
}

extension WorkspaceStore {
    var isAutomaticKeyboardOn: Bool {
        screenState.isAutomaticKeyboardOn
    }

    func setAutomaticKeyboard(_ isOn: Bool) {
        screenState.isAutomaticKeyboardOn = isOn
        productivityConfig.toolbarDefaults?.set(isOn, forKey: AutomaticKeyboardPreference.storageKey)
    }

    var pictureAnchor: CGPoint? {
        guard screenState.typingView == .typing,
              screenState.typedAt == cursorState.normalizedPosition,
              let cursor = textFocus?.cursor,
              cursor.surfaceRevision == readyInputSurfaceRevision
        else {
            return nil
        }
        return CGPoint(x: CGFloat(cursor.left + cursor.right) / 2, y: CGFloat(cursor.bottom))
    }

    func handleIncomingTextFocus(_ focus: TextFocus?) {
        let wasPassword = textFocus?.isPassword == true
        let isNewField = textFocus?.field != focus?.field || wasPassword != (focus?.isPassword == true)
        textFocus = focus
        if focus?.isPassword != true, dictationState == .failed(.ended(.passwordField)) {
            productivity.dictationState = .idle
        }
        closeMicrophoneIfBlocked()
        if focus?.isPassword == true, inputBlockReason == nil {
            screenState.passwordInputContentKind = .password
            finishPhoneText()
        } else if wasPassword {
            phoneTyping.passwordInput?.clearAndForget()
        }
        guard keyboardFollow.hasFirstReport else {
            keyboardFollow.hasFirstReport = true
            keyboardFollow.follow.startWithFocus(on: focus?.field)
            settleKeyboard()
            return
        }
        guard isNewField else {
            return
        }
        phoneTyping.input?.forgetSentText()
        keyboardFollow.follow.focusMoved(to: focus?.field)
        if screenSetup.isKeyboardShown {
            showTextCursor()
        }
        settleKeyboard()
    }

    func resetTextFocus() {
        keyboardFollow.settling?.cancel()
        textFocus = nil
        closeManualPasswordInput()
        if keyboardFollow.follow.isOpenByItself {
            setKeyboardShown(false)
        }
        keyboardFollow.follow.connectionLost()
        keyboardFollow = KeyboardFollowRuntime(follow: keyboardFollow.follow, delays: keyboardFollow.delays)
    }

    private func setKeyboardShown(_ isShown: Bool) {
        var next = screenSetup
        next.isKeyboardShown = isShown
        applyScreenSetup(next)
    }

    private var isHandBusy: Bool {
        !trackpadEngine.activeTouches.isEmpty
            || !pictureTouchEngine.activeTouches.isEmpty
            || trackpadEngine.buttonHold != .none
            || screenState.hasDeviceTouch
            || !physicalPointerTracker.heldButtons.isEmpty
            || keyboardFollow.isMacKeyDown
            || keyboardFollow.isToolFanOpen
            || keyboardFollow.isKeyboardPulled
    }

    func macKeysChanged(isDown: Bool) {
        keyboardFollow.isMacKeyDown = isDown
        handChanged()
    }

    func keyboardPulled(isDown: Bool) {
        keyboardFollow.isKeyboardPulled = isDown
        handChanged()
    }

    var isToolFanOpen: Bool {
        keyboardFollow.isToolFanOpen
    }

    func toolFanChanged(isOpen: Bool) {
        if isOpen {
            finishPhoneText()
            phoneTyping.passwordInput?.clearAndForget()
        }
        keyboardFollow.isToolFanOpen = isOpen
        handChanged()
    }

    func handChanged() {
        tellHoldersOfTakenButtons()
        let isBusy = isHandBusy
        guard keyboardFollow.wasHandBusy != isBusy else {
            return
        }
        keyboardFollow.wasHandBusy = isBusy
        guard !isBusy else {
            keyboardFollow.lastTouch = .now
            return
        }
        let afterLift = ContinuousClock.now + keyboardFollow.delays.afterLift
        let afterSecondTap = keyboardFollow.lastTouch.map { $0 + keyboardFollow.delays.secondTap }
        keyboardFollow.earliestStep = max(afterLift, afterSecondTap ?? afterLift)
        settleWaitingKeyboard()
        if deviceDisplay.isWaitingForDrop {
            settleDeviceDisplay()
        }
    }

    func settleWaitingKeyboard() {
        settleWaitingHardwareInput()
        if keyboardFollow.isWaiting {
            settleKeyboard()
        }
    }

    func settleKeyboard() {
        let delays = keyboardFollow.delays
        let delay = textFocus == nil ? delays.close : .zero
        keyboardFollow.isWaiting = false
        keyboardFollow.settling?.cancel()
        keyboardFollow.settling = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while !Task.isCancelled, let earliestStep = self?.keyboardFollow.earliestStep, earliestStep > .now {
                try? await Task.sleep(until: earliestStep)
            }
            if !Task.isCancelled {
                self?.followTextFocus()
            }
        }
    }

    private var mustKeyboardWait: Bool {
        isHandBusy || isDictationInUse || isFieldWithoutPicture
    }

    private var isFieldWithoutPicture: Bool {
        textFocus != nil && readyInputSurfaceRevision == nil
    }

    private var canOpenKeyboardByItself: Bool {
        inputBlockReason == nil && canUseOnScreenKeys && !screenSetup.hasGamepad
    }

    func speakKeyboard(isShown: Bool) {
        let sentence: LocalizedStringResource = isShown ? "Keyboard open" : "Keyboard closed"
        AccessibilityNotification.Announcement(String(localized: sentence)).post()
    }

    private func followTextFocus() {
        guard screenState.setupBeforeTabletop == nil, keyboardFollow.hasFirstReport,
              screenState.isAutomaticKeyboardOn,
              !screenState.hasHardwareKeyboard
        else {
            return
        }
        guard !mustKeyboardWait else {
            keyboardFollow.isWaiting = true
            return
        }
        let situation = KeyboardFollow.Situation(
            isKeyboardShown: screenSetup.isKeyboardShown,
            canOpen: canOpenKeyboardByItself
        )
        switch keyboardFollow.follow.step(in: situation) {
        case .open:
            setKeyboardShown(true)
            showTextCursor()
            speakKeyboard(isShown: true)
        case .close:
            setKeyboardShown(false)
            speakKeyboard(isShown: false)
        case nil:
            break
        }
    }
}

extension InputEvent {
    var isAction: Bool {
        switch self {
        case .pointerButton, .key, .systemAction, .typedText: true
        case let .dictatedText(text): !text.isEmpty
        case let .device(input): input.step == .press
        case .pointerMove, .scroll, .contentZoom: false
        }
    }
}
