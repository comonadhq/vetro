import SwiftUI

struct KeyboardTrackpadSettingsView: View {
    let store: WorkspaceStore
    @State private var showingGestureList = false
    @State private var showingToolbarEditor = false

    var body: some View {
        KitScrollPage {
            KitCard {
                KitLinkRow(
                    glyph: KitRowGlyph(systemImage: "slider.horizontal.3", tint: .indigo),
                    title: "Arrange Keys",
                    sentence: "Changes the order of the special keys and what a hold does."
                ) { showingToolbarEditor = true }
                KitLinkRow(
                    glyph: KitRowGlyph(systemImage: "hand.draw", tint: .blue),
                    title: "Gestures",
                    sentence: "Lists what each finger gesture does."
                ) { showingGestureList = true }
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
