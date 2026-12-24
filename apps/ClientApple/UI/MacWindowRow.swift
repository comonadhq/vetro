import SwiftUI

private let palette = KitPalette.standard

struct MacWindowRow: View {
    let title: String
    let detail: String
    var isSelected = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "macwindow", tint: .indigo),
            verbatimTitle: title,
            verbatimSubtitle: detail,
            action: action
        ) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.textAction.color)
                    .accessibilityLabel("Selected")
            }
        }
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
    }
}
