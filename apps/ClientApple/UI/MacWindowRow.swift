import SwiftUI

private let palette = KitPalette.standard

struct MacWindowRow: View {
    enum Placement {
        case underMac(iconSize: CGFloat, isFirst: Bool)
        case search(hostName: String)
    }

    let window: RecentWindow
    let artwork: MacAppArtwork
    let placement: Placement
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var tileSize: CGFloat = 26

    var body: some View {
        switch placement {
        case let .search(hostName):
            KitRow(
                glyph: artwork.glyph,
                verbatimTitle: window.shownTitle,
                verbatimSubtitle: window.subtitle(on: hostName),
                action: action
            )
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
        case let .underMac(iconSize, isFirst):
            let inset = KitMetrics.rowInset + (dynamicTypeSize.isAccessibilitySize ? 0 : iconSize + KitMetrics.tileGap)
            let size = min(tileSize, KitMetrics.largestTile)
            let gap: CGFloat = 12
            Button(action: action) {
                HStack(spacing: gap) {
                    MacAppTile(artwork: artwork, size: size)
                    labels
                }
                .padding(.leading, inset)
                .padding(.trailing, KitMetrics.rowInset)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .containerValue(\.kitDividerLeading, isFirst ? KitMetrics.rowInset : inset + size + gap)
        }
    }

    @ViewBuilder
    private var labels: some View {
        let title = Text(verbatim: window.shownTitle)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.textPrimary.color)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
        if let app = window.subtitle() {
            let detail = Text(verbatim: app).font(.footnote).foregroundStyle(palette.textSecondary.color)
            ViewThatFits(in: .horizontal) {
                if !dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: 0) {
                        title.fixedSize()
                        Spacer(minLength: 12)
                        detail.fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    title
                    detail.lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }
            }
        } else {
            title
        }
    }
}
