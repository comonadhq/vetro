import SwiftUI

struct GestureGuideSheetView: View {
    let mode: TouchGestureSheetMode
    let onDismiss: () -> Void

    var body: some View {
        KitSheet(
            title: mode.title,
            subtitle: mode.subtitle,
            onClose: onDismiss
        ) {
            KitScrollPage {
                ForEach(TouchGestureCategory.allCases) { category in
                    KitSection(header: category.title) {
                        ForEach(TouchGestureCatalog.entries(in: category)) { entry in
                            gestureRow(entry)
                        }
                    }
                }
                if mode == .firstRunGuide {
                    KitPrimaryButton(title: "Got It", action: onDismiss)
                        .accessibilityIdentifier("gestureGuide.dismissButton")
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
