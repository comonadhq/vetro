import SwiftUI

private let palette = KitPalette.standard

struct KitPlate<Content: View>: View {
    private let content: Content
    @Environment(\.pixelLength) private var pixelLength

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: KitRadius.outer, style: .continuous)
        VStack(spacing: 0) {
            Group(subviews: content) { parts in
                ForEach(parts) { part in
                    if part.id != parts.first?.id {
                        Rectangle()
                            .fill(palette.divider.color)
                            .frame(height: pixelLength)
                            .accessibilityHidden(true)
                    }
                    part
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(palette.card.color)
        .clipShape(outline)
        .overlay(alignment: .top) { VetroPrismEdge(outline: outline) }
    }
}
