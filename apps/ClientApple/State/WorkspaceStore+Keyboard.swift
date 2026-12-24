import CoreProtocol
import Foundation

extension WorkspaceStore {
    var canUseOnScreenKeys: Bool {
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
            noteTyping()
            tapOnScreenKey(scancode: cap.scancode, extraModifiers: cap.extraModifiers)
        case let .modifier(modifier):
            toggleOnScreenModifier(modifier)
        case let .system(action):
            triggerSystemAction(action)
        case .dictation:
            Task { await toggleDictation() }
        case .dictationLanguage:
            switchDictationLanguage()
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
        finishPhoneText()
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
        finishPhoneText()
        return enqueueInputEvents(keyboardForwarder.beginHeldOnScreenModifier(modifier))
    }

    @discardableResult
    func endHeldOnScreenModifier(_ modifier: ToolbarModifierKey) -> Task<Void, Never>? {
        let events = keyboardForwarder.endHeldOnScreenModifier(modifier)
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func handlePhysicalKeyDown(hidUsageCode: UInt16, modifiers: KeyModifiers) async {
        await enqueuePhysicalKeyDown(hidUsageCode: hidUsageCode, modifiers: modifiers)?.value
    }

    @discardableResult
    func enqueuePhysicalKeyDown(hidUsageCode: UInt16, modifiers: KeyModifiers) -> Task<Void, Never>? {
        showInputBlockNotice()
        guard isWorkspaceFocused,
              isEffectiveInputEnabled,
              !isToolFanOpen,
              activeTransport == nil || readyInputSurfaceRevision != nil
        else {
            return nil
        }
        let events = keyboardForwarder.handlePhysicalKeyDown(hidUsageCode: hidUsageCode, modifiers: modifiers)
        return enqueueInputEvents(events, physicalKeyDown: keyboardForwarder.lastPhysicalKeyDown)
    }

    func handlePhysicalKeyUp(hidUsageCode: UInt16, modifiers: KeyModifiers) async {
        await enqueuePhysicalKeyUp(hidUsageCode: hidUsageCode, modifiers: modifiers)?.value
    }

    @discardableResult
    func enqueuePhysicalKeyUp(hidUsageCode: UInt16, modifiers: KeyModifiers) -> Task<Void, Never>? {
        let events = keyboardForwarder.handlePhysicalKeyUp(hidUsageCode: hidUsageCode, modifiers: modifiers)
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    @discardableResult
    func enqueueReleaseHeldPhysicalKeysWithoutPausing() -> Task<Void, Never>? {
        let events = keyboardForwarder.releaseAllHeldKeysWithoutPausing()
        guard !events.isEmpty else {
            return nil
        }
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }
}
