import CoreProtocol
import Foundation

extension WorkspaceStore {
    private var canUseOnScreenKeys: Bool {
        connectionState.isConnected
            && activeTransport != nil
            && isWorkspaceFocused
            && isEffectiveInputEnabled
            && readyInputSurfaceRevision != nil
    }

    func setMouseButtonFromKey(isDown: Bool) {
        if isDown {
            guard canUseOnScreenKeys else {
                return
            }
            enqueueTrackpadOutput(trackpadEngine.pressButton(cursor: &cursorState))
        } else {
            dispatchCancelledTouchOutput(trackpadEngine.releaseButton(cursor: &cursorState))
        }
    }

    func press(_ role: MacKeyboardView.Role) {
        switch role {
        case let .type(cap):
            trackpadEngine.keyTyped()
            if screenState.typingView != .typing {
                screenState.typingView = .typing
            }
            tapOnScreenKey(scancode: cap.scancode, extraModifiers: cap.extraModifiers)
        case let .modifier(modifier):
            toggleOnScreenModifier(modifier)
        case let .system(action):
            triggerSystemAction(action)
        case .dictation:
            Task { await toggleDictation() }
        case .function:
            break
        }
    }

    func repeatPress(_ role: MacKeyboardView.Role) {
        if case let .type(cap) = role {
            tapOnScreenKey(scancode: cap.scancode, extraModifiers: cap.extraModifiers, isRepeat: true)
        }
    }

    func hold(_ action: ToolbarHoldAction) {
        switch action {
        case .none:
            break
        case let .modifier(modifier):
            beginHeldOnScreenModifier(modifier)
        case let .systemAction(action):
            triggerSystemAction(action)
        case let .shortcut(preset):
            triggerToolbarShortcut(preset)
        }
    }

    func toggleOnScreenModifier(_ modifier: KeyModifiers) {
        guard canUseOnScreenKeys else {
            return
        }
        keyboardForwarder.toggleOnScreenModifier(modifier)
    }

    @discardableResult
    func tapOnScreenKey(
        scancode: UInt16,
        extraModifiers: KeyModifiers = [],
        isRepeat: Bool = false
    ) -> Task<Void, Never>? {
        guard canUseOnScreenKeys else {
            return nil
        }
        let events = keyboardForwarder.tapOnScreenKey(
            scancode: scancode,
            extraModifiers: extraModifiers,
            isRepeat: isRepeat
        )
        return enqueueInputEvents(events, allowKeyUpCleanup: true)
    }

    @discardableResult
    func triggerSystemAction(_ action: SystemAction) -> Task<Void, Never>? {
        guard canUseOnScreenKeys else {
            return nil
        }
        let events: [InputEvent] = [.systemAction(action)]
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events)
    }

    @discardableResult
    func triggerToolbarShortcut(_ preset: ToolbarShortcutPreset) -> Task<Void, Never>? {
        guard canUseOnScreenKeys else {
            return nil
        }
        let events = keyboardForwarder.triggerShortcut(scancode: preset.scancode, modifiers: preset.modifiers)
        return enqueueInputEvents(events, allowKeyUpCleanup: true)
    }

    @discardableResult
    func beginHeldOnScreenModifier(_ modifier: ToolbarModifierKey) -> Task<Void, Never>? {
        guard canUseOnScreenKeys else {
            return nil
        }
        return enqueueInputEvents(keyboardForwarder.beginHeldOnScreenModifier(modifier))
    }

    @discardableResult
    func endHeldOnScreenModifier(_ modifier: ToolbarModifierKey) -> Task<Void, Never>? {
        let events = keyboardForwarder.endHeldOnScreenModifier(modifier)
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }
}
