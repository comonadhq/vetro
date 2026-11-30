import CoreProtocol
import SwiftUI
import UIKit

struct PhysicalKeyboardCaptureView: UIViewRepresentable {
    let store: WorkspaceStore
    let shouldCaptureFocus: Bool

    func makeUIView(context _: Context) -> PhysicalKeyboardResponderView {
        PhysicalKeyboardResponderView(store: store)
    }

    func updateUIView(_ uiView: PhysicalKeyboardResponderView, context _: Context) {
        uiView.store = store
        uiView.syncFirstResponder(shouldCaptureFocus: shouldCaptureFocus)
    }
}

@MainActor
final class PhysicalKeyboardResponderView: UIView {
    var store: WorkspaceStore

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for PhysicalKeyboardResponderView")
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncFirstResponder(shouldCaptureFocus: window != nil && store.isSceneActive && !store.isModalPresented)
    }

    func syncFirstResponder(shouldCaptureFocus: Bool) {
        guard window != nil else {
            return
        }
        let transitioned: Bool = if shouldCaptureFocus {
            !isFirstResponder && becomeFirstResponder()
        } else if isFirstResponder {
            resignFirstResponder()
        } else {
            false
        }
        let actualFocused = isFirstResponder
        if !transitioned, store.isResponderFocused != actualFocused {
            Task { @MainActor [weak self] in
                await self?.store.setWorkspaceFocused(actualFocused, reason: .workspaceBlurred)
            }
        }
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became, !store.isResponderFocused {
            Task { @MainActor [weak self] in
                await self?.store.setWorkspaceFocused(true)
            }
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            Task { @MainActor [weak self] in
                await self?.store.setWorkspaceFocused(false, reason: .workspaceBlurred)
            }
        }
        return resigned
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key else {
                continue
            }
            handled = true
            let usage = UInt16(truncatingIfNeeded: key.keyCode.rawValue)
            let flags = key.modifierFlags
            Task { @MainActor [weak self] in
                await self?.forwardPhysicalKey(hidUsageCode: usage, modifierFlags: flags, isDown: true)
            }
        }
        if !handled {
            super.pressesBegan(presses, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key else {
                continue
            }
            handled = true
            let usage = UInt16(truncatingIfNeeded: key.keyCode.rawValue)
            let flags = key.modifierFlags
            Task { @MainActor [weak self] in
                await self?.forwardPhysicalKey(hidUsageCode: usage, modifierFlags: flags, isDown: false)
            }
        }
        if !handled {
            super.pressesEnded(presses, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let cancelledKeys = presses.compactMap { press -> (hidUsageCode: UInt16, modifierFlags: UIKeyModifierFlags)? in
            guard let key = press.key else {
                return nil
            }
            return (UInt16(truncatingIfNeeded: key.keyCode.rawValue), key.modifierFlags)
        }
        Task { @MainActor [weak self] in
            await self?.releaseCancelledPhysicalKeys(cancelledKeys)
        }
        super.pressesCancelled(presses, with: event)
    }

    func releaseCancelledPhysicalKeys(
        _ keys: [(hidUsageCode: UInt16, modifierFlags: UIKeyModifierFlags)]
    ) async {
        if keys.isEmpty {
            await store.releaseHeldPhysicalKeysWithoutPausing()
        } else {
            for key in keys {
                await forwardPhysicalKey(
                    hidUsageCode: key.hidUsageCode,
                    modifierFlags: key.modifierFlags,
                    isDown: false
                )
            }
        }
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
