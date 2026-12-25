import SwiftUI

struct KeyboardTrackpadSettingsView: View {
    let store: WorkspaceStore
    @State private var showingGestureList = false
    @State private var showingToolbarEditor = false

    var body: some View {
        KitScrollPage {
            KitCard {
                FunctionRow(.arrangeKeys) { showingToolbarEditor = true }
                FunctionRow(.gestures) { showingGestureList = true }
                FunctionSwitch(
                    .automaticKeyboard,
                    isOn: Binding(get: { store.isAutomaticKeyboardOn }, set: { store.setAutomaticKeyboard($0) })
                )
            }
        }
        .sheet(isPresented: $showingGestureList) {
            GestureGuideSheetView {
                showingGestureList = false
            }
        }
        .sheet(isPresented: $showingToolbarEditor) {
            ToolbarEditorSheetView(store: store) {
                showingToolbarEditor = false
            }
        }
    }
}
