import SwiftUI

private let palette = KitPalette.standard

enum KitMetrics {
    static let cardRadius: CGFloat = 26
    static let rowInset: CGFloat = 16
    static let largestTile: CGFloat = 48
    static let tileGap: CGFloat = 14
    static let sheetWidth: CGFloat = 600
    static let pageTop: CGFloat = 8
    static let sectionSpacing: CGFloat = 28
    static let captionSpacing: CGFloat = 8
    static let pageWidth: CGFloat = 1040
    static let panelEnd: CGFloat = 12
}

extension ContainerValues {
    @Entry var kitDividerLeading: CGFloat = KitMetrics.rowInset
}

struct KitCard<Content: View>: View {
    private let content: Content
    @Environment(\.pixelLength) private var pixelLength

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        Rectangle()
                            .fill(palette.divider.color)
                            .frame(height: pixelLength)
                            .padding(.leading, row.containerValues.kitDividerLeading)
                            .padding(.trailing, KitMetrics.rowInset)
                            .accessibilityHidden(true)
                    }
                    row
                }
            }
        }
        .background(palette.card.color, in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
    }
}

struct KitSectionHeader: View {
    let title: LocalizedStringResource

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(palette.textPrimary.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KitMetrics.rowInset)
            .accessibilityAddTraits(.isHeader)
    }
}

struct KitFooter: View {
    let text: LocalizedStringResource

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KitMetrics.rowInset)
    }
}
