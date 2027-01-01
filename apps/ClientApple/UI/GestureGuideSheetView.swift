import SwiftUI

private let palette = KitPalette.standard

struct GestureGuideSheetView: View {
    let store: WorkspaceStore
    let onClose: () -> Void

    var body: some View {
        KitSheet(
            title: "Gestures",
            subtitle: "Touch gestures supported on this device.",
            onClose: onClose
        ) {
            KitScrollPage {
                KitCard { practiceAgainRow }
                ForEach(TouchGestureCategory.allCases) { category in
                    KitSection(header: category.title) {
                        ForEach(TouchGestureCatalog.entries(in: category)) { entry in
                            gestureRow(entry)
                        }
                    }
                }
            }
        }
    }

    private var practiceAgainRow: some View {
        let isConnected = store.connectionState.isConnected
        return KitRow(
            glyph: KitRowGlyph(systemImage: "arrow.counterclockwise", tint: .blue),
            title: "Practice Again",
            subtitle: isConnected ? "Starts now." : "Starts in your next Session.",
            action: store.practiceAgain,
            trailing: {
                if !isConnected, !store.touchAndToolbar.hasEndedPractice {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                        .accessibilityLabel("Selected")
                }
            }
        )
        .accessibilityIdentifier("gestureGuide.practiceAgain")
    }

    private func gestureRow(_ entry: TouchGestureEntry) -> some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: entry.systemImage, tint: entry.tint),
            title: entry.title,
            subtitle: "\(entry.gesture). \(entry.detail)"
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(entry.spokenLabel))
        .accessibilityIdentifier("gestureGuide.row.\(entry.id)")
    }
}
