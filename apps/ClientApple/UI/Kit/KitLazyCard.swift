import SwiftUI

private let palette = KitPalette.standard

struct KitLazyCard<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var dividerLeading = KitMetrics.rowInset
    @ViewBuilder let row: (Item) -> Row
    @Environment(\.pixelLength) private var pixelLength

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { item in
                VStack(spacing: 0) {
                    if item.id != items.first?.id {
                        Rectangle()
                            .fill(palette.divider.color)
                            .frame(height: pixelLength)
                            .padding(.leading, dividerLeading)
                            .padding(.trailing, KitMetrics.rowInset)
                            .accessibilityHidden(true)
                    }
                    row(item)
                }
            }
        }
        .background(palette.card.color, in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
    }
}
