import CoreProtocol
import Foundation

extension WorkspaceStore {
    var toolbarConfiguration: KeyboardToolbarConfiguration {
        touchAndToolbar.toolbarConfiguration
    }

    var isToolbarEditorPresented: Bool {
        get { touchAndToolbar.isToolbarEditorPresented }
        set { touchAndToolbar.isToolbarEditorPresented = newValue }
    }

    func openToolbarEditor() {
        touchAndToolbar.isToolbarEditorPresented = true
    }

    func dismissToolbarEditor() {
        touchAndToolbar.isToolbarEditorPresented = false
    }

    func moveToolbarKey(in row: ToolbarEditableRow, from sourceIndex: Int, to destinationIndex: Int) {
        let updated = touchAndToolbar.toolbarConfiguration.movingKey(in: row, from: sourceIndex, to: destinationIndex)
        applyToolbarConfiguration(updated)
    }

    func setToolbarHoldAction(_ action: ToolbarHoldAction, forKeyID keyID: String) {
        let updated = touchAndToolbar.toolbarConfiguration.settingHoldAction(action, forKeyID: keyID)
        applyToolbarConfiguration(updated)
    }

    func resetToolbarConfiguration() {
        applyToolbarConfiguration(.default)
    }

    private func applyToolbarConfiguration(_ configuration: KeyboardToolbarConfiguration) {
        let normalized = configuration.normalized()
        touchAndToolbar.toolbarConfiguration = normalized
        KeyboardToolbarPreference.save(normalized, to: productivityConfig.toolbarDefaults)
    }

    func beginHeldOnScreenModifier(_ modifier: ToolbarModifierKey) async {
        guard connectionState.isConnected,
              activeTransport != nil,
              isWorkspaceFocused,
              isEffectiveInputEnabled,
              readyInputSurfaceRevision != nil
        else {
            return
        }
        let events = keyboardForwarder.beginHeldOnScreenModifier(modifier)
        guard !events.isEmpty else {
            return
        }
        await dispatchInputEvents(events)
    }

    func endHeldOnScreenModifier(_ modifier: ToolbarModifierKey) async {
        let events = keyboardForwarder.endHeldOnScreenModifier(modifier)
        guard !events.isEmpty else {
            return
        }
        await dispatchInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func triggerToolbarHoldAction(_ action: ToolbarHoldAction) async {
        guard connectionState.isConnected,
              activeTransport != nil,
              isWorkspaceFocused,
              isEffectiveInputEnabled,
              readyInputSurfaceRevision != nil
        else {
            return
        }
        switch action {
        case .none:
            break
        case let .modifier(modifier):
            await beginHeldOnScreenModifier(modifier)
        case let .systemAction(systemAction):
            await triggerSystemAction(systemAction)
        case let .shortcut(preset):
            let events = keyboardForwarder.triggerShortcut(
                scancode: preset.scancode,
                modifiers: preset.modifiers
            )
            await dispatchInputEvents(events, allowKeyUpCleanup: true)
        }
    }
}
