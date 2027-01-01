import SwiftUI

private let palette = KitPalette.standard

struct KeyboardTrackpadSettingsView: View {
    let store: WorkspaceStore
    @State private var showingGestureList = false
    @State private var showingToolbarEditor = false
    @State private var showingDictationLanguages = false

    var body: some View {
        KitScrollPage {
            KitCard {
                FunctionRow(.arrangeKeys) { showingToolbarEditor = true }
                FunctionRow(.gestures) { showingGestureList = true }
                FunctionRow(.dictationLanguages) { showingDictationLanguages = true }
                FunctionSwitch(
                    .automaticKeyboard,
                    isOn: Binding(get: { store.isAutomaticKeyboardOn }, set: { store.setAutomaticKeyboard($0) })
                )
            }
            KitCard {
                FunctionSwitch(
                    .leftHandedControls,
                    isOn: Binding(get: { store.isLeftHanded }, set: { store.setLeftHanded($0) })
                )
            }
            keyFeedback
        }
        .sheet(isPresented: $showingGestureList) {
            GestureGuideSheetView(store: store) {
                showingGestureList = false
            }
        }
        .sheet(isPresented: $showingDictationLanguages) {
            DictationLanguagesSheetView(store: store) {
                showingDictationLanguages = false
            }
        }
        .sheet(isPresented: $showingToolbarEditor) {
            ToolbarEditorSheetView(store: store) {
                showingToolbarEditor = false
            }
        }
    }

    private var keyFeedback: some View {
        KitSection(
            header: VetroFunction.keyFeedback.title,
            footer: "Plays for each key of the Mac keyboard on this screen. Silent mode stops the sound."
        ) {
            ForEach(KeyFeedback.allCases) { choice in
                KitRow(
                    glyph: KitRowGlyph(systemImage: choice.systemImage, tint: choice.tint),
                    title: choice.title,
                    action: { select(choice) },
                    trailing: {
                        if store.keyFeedback == choice {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(palette.textAction.color)
                                .accessibilityLabel("Selected")
                        }
                    }
                )
            }
        }
        .home(.keyFeedback)
    }

    private func select(_ choice: KeyFeedback) {
        store.setKeyFeedback(choice)
        SystemKeyFeedbackPlayer.shared.play([.letter], as: choice)
    }
}

private extension KeyFeedback {
    var systemImage: String {
        switch self {
        case .off: "speaker.slash"
        case .systemClick: "iphone.gen3.radiowaves.left.and.right"
        case .mechanical: "keyboard"
        }
    }

    var tint: KitTint {
        switch self {
        case .off: .gray
        case .systemClick: .blue
        case .mechanical: .indigo
        }
    }
}
