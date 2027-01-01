import SwiftUI

extension WorkspaceRootView {
    var isCommandsSheetPresented: Binding<Bool> {
        Binding(
            get: { !isPrivacyLocked && store.menus.isSheetPresented },
            set: { if !$0 { store.closeMenuSearch() } }
        )
    }

    var shortcutEditor: Binding<ShortcutEditorState?> {
        Binding(
            get: { isPrivacyLocked ? nil : store.productivity.shortcutEditor },
            set: { if $0 == nil { store.closeShortcutEditor() } }
        )
    }

    func commandSheets(facts: FunctionFacts) -> some ViewModifier {
        CommandSheets(
            store: store,
            editor: shortcutEditor,
            isCommandsPresented: isCommandsSheetPresented,
            onDismiss: runAfterMacPanel,
            commands: { commandsSheet(facts: facts) }
        )
    }

    var gesturesPage: some View {
        GestureGuideSheetView(store: store) { store.openPage = nil }
    }

    func functionFacts(in snapshot: FoldGeometrySnapshot) -> FunctionFacts {
        var facts = store.functionFacts
        facts.canSplit = FoldGeometryAdapter.canSplit(snapshot)
        return facts
    }

    private func sessionActions(facts: FunctionFacts) -> [VetroAction] {
        let tools = ScreenTool.allCases.compactMap { tool in
            tool.function.map { function in
                VetroAction(function, isOn: facts.isSelected(tool, in: store.shownScreenSetup)) { selectTool(tool) }
            }
        }
        let sendFile = VetroAction(.sendFile) { showingFileImporter = true }
        let sendPhotos = VetroAction(.sendPhotos) { store.openPhotoPicker() }
        let end = VetroAction(.endSession) { endSession() }
        let editKeys = VetroAction(.editShortcutBar) { store.openShortcutEditor() }
        return tools + store.macSwitches + store.macModes + [store.sendClipboardAction, sendFile, sendPhotos]
            + store.macToolActions + [editKeys, end]
    }

    func commandsSheet(facts: FunctionFacts) -> some View {
        CommandsSheetView(
            store: store,
            facts: facts,
            actions: sessionActions(facts: facts),
            openHome: openHome
        ) { action in
            afterMacPanel = action
            store.closeMenuSearch()
        }
    }

    private func showKeyboard(with function: VetroFunction) {
        store.closeSpeedCard()
        if function == .dictation {
            store.swapKeyboard(to: .mac)
        }
        if !store.screenSetup.isKeyboardShown {
            selectTool(.keyboard)
        }
    }

    private func opensMac(of hit: FunctionHit) -> Bool {
        guard let mac = hit.mac, hit.function.place.needsSession else {
            return false
        }
        if !store.connectionState.isConnected {
            store.openMac(mac, at: hit.function == .switchMac ? .desktop : .function(hit.function))
        } else if hit.function == .switchMac {
            Task { await store.switchMac(to: mac) }
        } else {
            return false
        }
        return true
    }

    func openHome(of hit: FunctionHit) {
        guard !opensMac(of: hit) else {
            return
        }
        store.shownFunction = hit.function
        switch hit.function.place {
        case .settings:
            store.openPage = .settings
        case .macDetails:
            hit.mac.map(store.showMac)
        case .paymentPage:
            store.isPlanPagePresented = true
        case .thisMac:
            isMacPanelPresented = true
        case .windows:
            store.displayFocusState.isDisplayFocusSheetPresented = true
        case .controls, .zoomPill:
            store.closeSpeedCard()
            isToolFanOpen = hit.function.place == .controls
        case .macKeyboard:
            showKeyboard(with: hit.function)
        case .shortcutBar:
            store.openShortcutEditor()
        case .macPicture:
            Task { await store.showMacLock() }
        case .commands:
            store.openMenuSearch()
        case .firstScreen:
            store.openFirstScreenFunction(of: hit)
        }
    }
}

private extension WorkspaceStore {
    func openFirstScreenFunction(of hit: FunctionHit) {
        guard let mac = hit.mac else {
            pairingEntry = PairingEntry()
            return
        }
        #if VETRO_WORD_LINE
            if hit.function == .useAsMicrophone {
                openPage = .macDetailsPage(mac, .microphone)
                return
            }
        #endif
        openMac(mac)
    }
}

private struct CommandSheets<Commands: View>: ViewModifier {
    let store: WorkspaceStore
    let editor: Binding<ShortcutEditorState?>
    let isCommandsPresented: Binding<Bool>
    let onDismiss: () -> Void
    let commands: () -> Commands

    func body(content: Content) -> some View {
        content
            .closingSheet(item: editor) { editor in
                ShortcutEditorSheetView(store: store, app: editor.app)
            }
            .closingSheet(isPresented: isCommandsPresented, onDismiss: onDismiss, content: commands)
    }
}
