import SwiftUI

extension WorkspaceRootView {
    var isCommandsSheetPresented: Binding<Bool> {
        Binding(
            get: { !isPrivacyLocked && store.menus.isSheetPresented },
            set: { if !$0 { store.closeMenuSearch() } }
        )
    }

    func functionFacts(in snapshot: FoldGeometrySnapshot) -> FunctionFacts {
        var facts = store.functionFacts
        facts.canSplit = FoldGeometryAdapter.canSplit(snapshot)
        return facts
    }

    private var sessionActions: [VetroAction] {
        let tools = ScreenTool.allCases.compactMap { tool in
            tool.function.map { function in
                VetroAction(function, isOn: store.shownScreenSetup.isActive(tool)) { selectTool(tool) }
            }
        }
        let sendFile = VetroAction(.sendFile) { showingFileImporter = true }
        let endSession = VetroAction(.endSession) { await store.disconnect(reason: "user disconnected") }
        return tools + store.macSwitches + [store.sendClipboardAction, sendFile] + store.macToolActions + [endSession]
    }

    func commandsSheet(facts: FunctionFacts) -> some View {
        CommandsSheetView(
            store: store,
            facts: facts,
            actions: sessionActions,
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

    func openHome(of hit: FunctionHit) {
        if let mac = hit.mac, hit.function.place.needsSession, !store.connectionState.isConnected {
            store.openMac(mac, at: .function(hit.function))
            return
        }
        store.shownFunction = hit.function
        switch hit.function.place {
        case .settings:
            store.openPage = .settings
        case .macDetails:
            store.openPage = hit.mac.map(WorkspacePage.macDetails)
        case .paymentPage:
            store.isPlanPagePresented = true
        case .thisMac:
            isMacPanelPresented = true
        case .windows:
            store.displayFocusState.isDisplayFocusSheetPresented = true
        case .controls:
            isToolFanOpen = true
        case .macKeyboard:
            showKeyboard(with: hit.function)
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
        openMac(mac)
    }
}
