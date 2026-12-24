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
