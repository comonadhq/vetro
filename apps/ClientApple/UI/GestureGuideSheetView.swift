import SwiftUI

struct GestureGuideSheetView: View {
    let onClose: () -> Void

    var body: some View {
        KitSheet(
            title: "Touch Gestures",
            subtitle: "Touch gestures supported on this device.",
            onClose: onClose
        ) {
            KitScrollPage {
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
