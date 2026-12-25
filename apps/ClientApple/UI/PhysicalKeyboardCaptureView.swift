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
            usesPhoneKeyboard: store.isPhoneKeyboardOpen
        )
    }
}

@MainActor
final class PhysicalKeyboardResponderView: UIView {
    var store: WorkspaceStore
    let phoneInput: PhoneKeyboardInputView
    private var focusTask: Task<Void, Never>?

    init(store: WorkspaceStore) {
        self.store = store
        phoneInput = PhoneKeyboardInputView(store: store)
        super.init(frame: .zero)
        backgroundColor = .clear
        addSubview(phoneInput)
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
        syncFirstResponder(
            shouldCaptureFocus: window != nil
                && store.isSceneActive
                && !store.isModalPresented
                && !store.faceIDLockController.shouldBlockVideoFrames,
            usesPhoneKeyboard: store.isPhoneKeyboardOpen
        )
    }

    func syncFirstResponderAfterUpdate(shouldCaptureFocus: Bool, usesPhoneKeyboard: Bool) {
        focusTask?.cancel()
        focusTask = Task { [weak self] in
            if !Task.isCancelled {
                self?.syncFirstResponder(shouldCaptureFocus: shouldCaptureFocus, usesPhoneKeyboard: usesPhoneKeyboard)
            }
        }
    }

    func syncFirstResponder(shouldCaptureFocus: Bool, usesPhoneKeyboard: Bool = false) {
        guard window != nil else {
            return
        }
        let wanted: UIView = usesPhoneKeyboard ? phoneInput : self
        if shouldCaptureFocus {
            if !wanted.isFirstResponder {
                phoneInput.leave(wanted.becomeFirstResponder)
            }
        } else if isFirstResponder {
            _ = resignFirstResponder()
        } else if phoneInput.isFirstResponder {
            phoneInput.leave(phoneInput.resignFirstResponder)
        }
        let actualFocused = isFirstResponder || phoneInput.isFirstResponder
        if store.isResponderFocused != actualFocused {
            store.updateWorkspaceFocus(actualFocused, reason: .workspaceBlurred)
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
            store.keyboardViewResigned(isSwap: phoneInput.isLeaving)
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
                enqueuePhysicalKeyDown(hidUsageCode: usage, modifiers: modifiers)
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
