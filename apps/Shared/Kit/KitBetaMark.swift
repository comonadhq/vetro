import SwiftUI

private let palette = KitPalette.standard

struct KitBetaMark: View {
    var body: some View {
        Text("Beta")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(palette.textBadge.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(palette.badge.color, in: .capsule)
            .fixedSize()
    }
}
