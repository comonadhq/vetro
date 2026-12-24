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
}
