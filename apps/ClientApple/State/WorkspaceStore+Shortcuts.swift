import CoreProtocol
import Foundation

extension WorkspaceStore {
    var frontmostAppBundleID: FrontmostAppBundleID? {
        productivity.frontmostAppBundleID
    }

    var activeShortcutPreset: ShortcutPreset {
        productivity.activeShortcutPreset
    }

    var activeShortcutBindings: [ShortcutBinding] {
        productivity.activeShortcutPreset.bindings
    }

    var isShortcutBarVisible: Bool {
        productivity.isShortcutBarVisible
    }

    func toggleShortcutBar() {
        setShortcutBarVisible(!productivity.isShortcutBarVisible)
    }

    func setShortcutBarVisible(_ visible: Bool) {
        productivity.isShortcutBarVisible = visible
        productivityConfig.toolbarDefaults?.set(visible, forKey: ClientProductivityState.shortcutBarKey)
    }

    func handleIncomingFrontmostApp(_ bundleID: FrontmostAppBundleID?) {
        productivity.frontmostAppBundleID = bundleID
        productivity.activeShortcutPreset = ShortcutPreset.forFrontmostApp(bundleID)
        loadKeptMenuCommands()
        askForRecentWindowsSoon()
        if menus.isSheetPresented {
            productivity.menus.outcome = nil
            searchMenus()
        }
    }

    func triggerShortcut(_ binding: ShortcutBinding) async {
        showInputBlockNotice()
        guard isWorkspaceFocused, isEffectiveInputEnabled, readyInputSurfaceRevision != nil else {
            return
        }
        let events = keyboardForwarder.triggerShortcut(
            scancode: binding.keyStroke.scancode,
            modifiers: binding.keyStroke.modifiers
        )
        await dispatchInputEvents(events, allowKeyUpCleanup: true)
    }

    func triggerShortcut(_ action: ShortcutAction) async {
        await triggerShortcut(productivity.activeShortcutPreset.binding(for: action))
    }
}
