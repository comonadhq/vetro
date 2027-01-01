import CoreProtocol
import Foundation

extension WorkspaceStore {
    var frontmostAppBundleID: FrontmostAppBundleID? {
        productivity.frontmostAppBundleID
    }

    var activeShortcutPreset: ShortcutPreset {
        productivity.activeShortcutPreset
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
        let appChanged = bundleID != frontmostAppBundleID
        if appChanged {
            stopMovingGamepad()
        }
        productivity.frontmostAppBundleID = bundleID
        productivity.activeShortcutPreset = ShortcutPreset.forFrontmostApp(bundleID)
        if !productivity.hasFrontmostAppReport {
            productivity.hasFrontmostAppReport = true
            nameAppOfOpenEditor(bundleID)
        }
        loadGamepadSettings(appChanged: appChanged)
        askForRecentWindowsSoon()
        if menus.isSheetPresented {
            productivity.menus.outcome = nil
            searchMenus()
        }
    }

    func triggerShortcut(_ keyStroke: ShortcutKeyStroke) async {
        showInputBlockNotice()
        guard isWorkspaceFocused, isEffectiveInputEnabled, readyInputSurfaceRevision != nil else {
            return
        }
        let events = keyboardForwarder.triggerShortcut(
            scancode: keyStroke.scancode,
            modifiers: keyStroke.modifiers
        )
        await dispatchInputEvents(events, allowKeyUpCleanup: true)
    }

    func triggerShortcut(_ action: ShortcutAction) async {
        await triggerShortcut(productivity.activeShortcutPreset.keyStroke(for: action))
    }
}

struct ShortcutEditorState: Equatable, Identifiable {
    let id = UUID()
    var app: FrontmostAppBundleID?
}

extension WorkspaceStore {
    var shortcutKeys: ShortcutBarKeys {
        productivity.shortcutKeys
    }

    var shownShortcutScope: ShortcutScope {
        shortcutKeys.scope(for: frontmostAppBundleID)
    }

    var shownShortcutKeys: [ShortcutBarKey] {
        shortcutKeys.keys(in: shownShortcutScope).filter { key in
            if case .command = key { isMenuSearchKnownToMac } else { true }
        }
    }

    func openShortcutEditor() {
        guard !isSample else {
            openPage = .ownMac
            return
        }
        productivity.shortcutEditor = ShortcutEditorState(app: frontmostAppBundleID)
    }

    private func nameAppOfOpenEditor(_ bundleID: FrontmostAppBundleID?) {
        if let editor = productivity.shortcutEditor, editor.app == nil {
            productivity.shortcutEditor?.app = bundleID
        }
    }

    func closeShortcutEditor() {
        productivity.shortcutEditor = nil
    }

    func loadShortcutKeys() {
        guard let hostKey = activeConnectedHostPublicKeyHex, productivity.shortcutKeysHost != hostKey else {
            return
        }
        productivity.shortcutKeysHost = hostKey
        productivity.shortcutKeys = ShortcutBarKeys.load(hostKey: hostKey, from: productivityConfig.toolbarDefaults)
    }

    func forgetShortcutKeys(hostKey: String) {
        productivityConfig.toolbarDefaults?.removeObject(forKey: ClientCompanion.preference(hostKey))
        ShortcutBarKeys.remove(hostKey: hostKey, from: productivityConfig.toolbarDefaults)
        if productivity.shortcutKeysHost == hostKey {
            productivity.shortcutKeysHost = nil
            productivity.shortcutKeys = ShortcutBarKeys()
        }
    }

    func saveOwnShortcut(_ own: OwnShortcut, replacing old: OwnShortcut?, in scope: ShortcutScope) {
        changeShortcutKeys { keys in
            if let old {
                keys.replace(.own(old), with: .own(own), in: scope)
            } else {
                keys.add(.own(own), to: scope)
            }
        }
        setShortcutBarVisible(true)
    }

    func changeShortcutKeys(_ change: (inout ShortcutBarKeys) -> Void) {
        guard let hostKey = activeConnectedHostPublicKeyHex else {
            return
        }
        change(&productivity.shortcutKeys)
        shortcutKeys.save(hostKey: hostKey, to: productivityConfig.toolbarDefaults)
    }

    func press(_ key: ShortcutBarKey, in scope: ShortcutScope) async {
        switch key {
        case let .preset(action): await triggerShortcut(scope.preset.keyStroke(for: action))
        case let .command(command): await runMenuCommand(command)
        case let .own(own): await triggerShortcut(own.keyStroke)
        }
    }
}
