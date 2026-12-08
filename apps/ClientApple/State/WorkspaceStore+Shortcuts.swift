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
        productivity.isShortcutBarVisible.toggle()
    }

    func setShortcutBarVisible(_ visible: Bool) {
        productivity.isShortcutBarVisible = visible
    }

    func handleIncomingFrontmostApp(_ bundleID: FrontmostAppBundleID?) {
        productivity.frontmostAppBundleID = bundleID
        productivity.activeShortcutPreset = ShortcutPreset.forFrontmostApp(bundleID)
    }

    func triggerShortcut(_ action: ShortcutAction) async {
        guard isWorkspaceFocused, isEffectiveInputEnabled, readyInputSurfaceRevision != nil else {
            return
        }
        let stroke = productivity.activeShortcutPreset.keyStroke(for: action)
        let events = keyboardForwarder.triggerShortcut(scancode: stroke.scancode, modifiers: stroke.modifiers)
        await dispatchInputEvents(events, allowKeyUpCleanup: true)
    }
}
