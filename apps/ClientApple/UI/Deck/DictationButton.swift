import SwiftUI

private let palette = KitPalette.standard

struct DictationButton: View {
    let store: WorkspaceStore

    private static let size: CGFloat = 44

    var body: some View {
        let isActive = store.isDictationActive
        Button {
            Task { await store.toggleDictation() }
        } label: {
            Image(systemName: isActive ? "mic.fill" : "mic")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : palette.textBarGlyph.color)
                .frame(width: Self.size, height: Self.size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(
            .regular.tint(isActive ? KitTint.blue.color : palette.barButton.color).interactive(),
            in: .circle
        )
        .disabled(!store.isEffectiveInputEnabled && !isActive)
        .accessibilityLabel(isActive ? "Stop Dictation" : "Start Dictation")
        .accessibilityValue(isActive ? "On" : "Off")
        .accessibilityHint(
            Text(WorkspaceAccessibilityCopy.dictationHint(
                isInputEnabled: store.isEffectiveInputEnabled,
                isActive: isActive
            ))
        )
        .accessibilityIdentifier("workspace.deckDictationButton")
    }
}
