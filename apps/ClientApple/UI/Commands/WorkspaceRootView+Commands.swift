import SwiftUI

extension WorkspaceRootView {
    var isCommandsSheetPresented: Binding<Bool> {
        Binding(get: { store.menus.isSheetPresented }, set: { if !$0 { store.closeMenuSearch() } })
    }

    private func searchableActions(canSplit: Bool) -> [VetroAction] {
        let tools = ScreenTool.offered(canSplit: canSplit).filter { $0 != .commands }.map { tool in
            VetroAction(id: tool.rawValue, title: tool.title, systemImage: tool.systemImage) { selectTool(tool) }
        }
        let sendFile = VetroAction(
            id: "sendFile",
            title: "Send File",
            systemImage: "arrow.up.doc",
            isEnabled: store.isEffectiveInputEnabled && store.fileTransferMenuMode == .send
        ) { showingFileImporter = true }
        let endSession = VetroAction(id: "endSession", title: "End Session", systemImage: "xmark.circle") {
            await store.disconnect(reason: "user disconnected")
        }
        return tools + store.soundAndClipboardActions + [sendFile] + store.macToolActions + [endSession]
    }

    func commandsSheet(canSplit: Bool) -> some View {
        CommandsSheetView(
            store: store,
            actions: searchableActions(canSplit: canSplit),
            isReadOnlyMac: isReadOnlyMac
        ) { action in
            afterMacPanel = action
            store.closeMenuSearch()
        }
    }
}
