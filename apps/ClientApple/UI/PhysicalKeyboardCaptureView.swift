import CoreProtocol
import SwiftUI
import UIKit

struct PhysicalKeyboardCaptureView: UIViewRepresentable {
    let store: WorkspaceStore
    let shouldCaptureFocus: Bool
    var phoneTextPlace = CGRect.zero
    var isTextReachable = false

    func makeUIView(context _: Context) -> PhysicalKeyboardResponderView {
        PhysicalKeyboardResponderView(store: store)
    }

    func updateUIView(_ uiView: PhysicalKeyboardResponderView, context _: Context) {
        uiView.store = store
        uiView.phoneInput.sync(
            store: store,
            place: uiView.convert(phoneTextPlace, from: nil),
            isReachable: isTextReachable
        )
        uiView.syncFirstResponderAfterUpdate(
            shouldCaptureFocus: shouldCaptureFocus,
            mode: store.keyboardResponderMode
        )
    }
}

@MainActor
final class PhysicalKeyboardResponderView: UIView {
    var store: WorkspaceStore
    let phoneInput: PhoneKeyboardInputView
    private var focusTask: Task<Void, Never>?
    private var lastShouldCaptureFocus = false

    init(store: WorkspaceStore) {
        self.store = store
        phoneInput = PhoneKeyboardInputView(store: store)
        super.init(frame: .zero)
        backgroundColor = .clear
        addSubview(phoneInput)
        store.phoneTyping.onPasswordResponderMounted = { [weak self] in
            guard let self else { return }
            self.syncFirstResponderAfterUpdate(
                shouldCaptureFocus: self.lastShouldCaptureFocus,
                mode: self.store.keyboardResponderMode
            )
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for PhysicalKeyboardResponderView")
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration {
        .none
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let capture = window != nil
            && store.isSceneActive
            && !store.isModalPresented
            && !store.faceIDLockController.shouldBlockVideoFrames
        syncFirstResponder(shouldCaptureFocus: capture, mode: store.keyboardResponderMode)
    }

    func syncFirstResponderAfterUpdate(shouldCaptureFocus: Bool, mode: KeyboardResponderMode) {
        lastShouldCaptureFocus = shouldCaptureFocus
        focusTask?.cancel()
        focusTask = Task { [weak self] in
            if !Task.isCancelled {
                self?.syncFirstResponder(shouldCaptureFocus: shouldCaptureFocus, mode: mode)
            }
        }
    }

    func syncFirstResponder(shouldCaptureFocus: Bool, usesPhoneKeyboard: Bool = false) {
        let mode: KeyboardResponderMode = if store.keyboardResponderMode == .phonePassword {
            .phonePassword
        } else {
            usesPhoneKeyboard ? .phoneText : .hardwareOnly
        }
        syncFirstResponder(shouldCaptureFocus: shouldCaptureFocus, mode: mode)
    }

    func syncFirstResponder(shouldCaptureFocus: Bool, mode: KeyboardResponderMode) {
        lastShouldCaptureFocus = shouldCaptureFocus
        guard window != nil else {
            return
        }
        let passwordInput = store.phoneTyping.passwordInput
        if shouldCaptureFocus {
            focusResponder(for: mode, passwordInput: passwordInput)
        } else {
            resignActiveResponder(passwordInput: passwordInput)
        }
        let actualFocused = isFirstResponder
            || phoneInput.isFirstResponder
            || (passwordInput?.isFirstResponder == true)
        if store.isResponderFocused != actualFocused {
            store.updateWorkspaceFocus(actualFocused, reason: .workspaceBlurred)
        }
    }

    private func focusResponder(for mode: KeyboardResponderMode, passwordInput: (any PhonePasswordTextInput)?) {
        switch mode {
        case .phonePassword:
            if let passwordInput, passwordInput.hasWindow {
                if !passwordInput.isFirstResponder {
                    leaveAllInputs { passwordInput.focusAsFirstResponder() }
                }
            } else if !isFirstResponder {
                leaveAllInputs { self.becomeFirstResponder() }
            }
        case .phoneText:
            if !phoneInput.isFirstResponder {
                leaveAllInputs { phoneInput.becomeFirstResponder() }
            }
        case .hardwareOnly:
            if !isFirstResponder {
                leaveAllInputs { self.becomeFirstResponder() }
            }
        }
    }

    private var keepsPasswordResponderWhileInactive: Bool {
        !store.isSceneActive
            && store.faceIDLockController.sceneState == .inactive
            && store.keepsLiveScreenDuringTransientInactive
            && store.keyboardResponderMode == .phonePassword
            && !store.isModalPresented
            && !store.displayFocusState.isDisplayFocusSheetPresented
            && store.tailnetSignInSheet == nil
            && !store.isAnswerPanelOpen
            && !store.faceIDLockController.shouldBlockVideoFrames
    }

    private func resignActiveResponder(passwordInput: (any PhonePasswordTextInput)?) {
        if isFirstResponder {
            _ = resignFirstResponder()
        } else if phoneInput.isFirstResponder {
            phoneInput.leave(phoneInput.resignFirstResponder)
        } else if let passwordInput, passwordInput.isFirstResponder, !keepsPasswordResponderWhileInactive {
            passwordInput.leave(passwordInput.resignAsFirstResponder)
        }
    }

    private func leaveAllInputs(_ change: () -> Bool) {
        let passwordInput = store.phoneTyping.passwordInput
        if let passwordInput {
            passwordInput.leave {
                phoneInput.leave(change)
                return true
            }
        } else {
            phoneInput.leave(change)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            store.updateWorkspaceFocus(true)
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            let isSwap = phoneInput.isLeaving || (store.phoneTyping.passwordInput?.isLeaving == true)
            store.keyboardViewResigned(isSwap: isSwap)
        }
        return resigned
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !store.forwardPresses(presses, isDown: true) {
            super.pressesBegan(presses, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !store.forwardPresses(presses, isDown: false) {
            super.pressesEnded(presses, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        store.cancelPresses(presses)
        super.pressesCancelled(presses, with: event)
    }

    func forwardPhysicalKey(hidUsageCode: UInt16, modifierFlags: UIKeyModifierFlags, isDown: Bool) async {
        let modifiers = Self.mapModifiers(modifierFlags)
        if isDown {
            await store.handlePhysicalKeyDown(hidUsageCode: hidUsageCode, modifiers: modifiers)
        } else {
            await store.handlePhysicalKeyUp(hidUsageCode: hidUsageCode, modifiers: modifiers)
        }
    }

    static func mapModifiers(_ flags: UIKeyModifierFlags) -> KeyModifiers {
        var result: KeyModifiers = []
        if flags.contains(.shift) {
            result.insert(.shift)
        }
        if flags.contains(.control) {
            result.insert(.control)
        }
        if flags.contains(.alternate) {
            result.insert(.option)
        }
        if flags.contains(.command) {
            result.insert(.command)
        }
        if flags.contains(.alphaShift) {
            result.insert(.capsLock)
        }
        return result
    }
}

extension WorkspaceStore {
    func keyboardViewResigned(isSwap: Bool) {
        if isSwap {
            enqueueReleaseHeldPhysicalKeysWithoutPausing()
        } else {
            updateWorkspaceFocus(false, reason: .workspaceBlurred)
        }
    }

    func forwardPresses(_ presses: Set<UIPress>, isDown: Bool) -> Bool {
        let keys = presses.compactMap(\.key)
        for key in keys {
            let usage = UInt16(truncatingIfNeeded: key.keyCode.rawValue)
            let modifiers = PhysicalKeyboardResponderView.mapModifiers(key.modifierFlags)
            if isDown {
                if !typeInSample(key.characters, modifiers: modifiers) {
                    enqueuePhysicalKeyDown(hidUsageCode: usage, modifiers: modifiers)
                }
            } else {
                enqueuePhysicalKeyUp(hidUsageCode: usage, modifiers: modifiers)
            }
        }
        return !keys.isEmpty
    }

    func cancelPresses(_ presses: Set<UIPress>) {
        if !forwardPresses(presses, isDown: false) {
            enqueueReleaseHeldPhysicalKeysWithoutPausing()
        }
    }
}
