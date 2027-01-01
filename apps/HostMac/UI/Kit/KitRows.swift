import SwiftUI

private let palette = KitPalette.standard

struct KitGlyphTile: View {
    let systemImage: String
    let tint: KitTint
    let size: CGFloat

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.color.gradient, in: .rect(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct KitRowGlyph {
    let systemImage: String
    let tint: KitTint
}

struct KitRow<Trailing: View>: View {
    private static var tileSize: CGFloat {
        28
    }

    private let glyph: KitRowGlyph?
    private let title: String
    private let isBeta: Bool
    private let subtitle: String?
    private let isSubtitleMonospaced: Bool
    private let trailing: Trailing

    init(
        glyph: KitRowGlyph? = nil,
        title: String,
        isBeta: Bool = false,
        subtitle: String? = nil,
        isSubtitleMonospaced: Bool = false,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.glyph = glyph
        self.title = title
        self.isBeta = isBeta
        self.subtitle = subtitle
        self.isSubtitleMonospaced = isSubtitleMonospaced
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: KitMetrics.tileGap) {
            if let glyph {
                KitGlyphTile(systemImage: glyph.systemImage, tint: glyph.tint, size: Self.tileSize)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .foregroundStyle(palette.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if isBeta { KitBetaMark() }
                }
                if let subtitle {
                    Text(subtitle)
                        .kitType(isSubtitleMonospaced ? .data : .detail)
                        .foregroundStyle(palette.textSecondary.color)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .containerValue(
            \.kitDividerLeading,
            glyph == nil ? KitMetrics.rowInset : KitMetrics.rowInset + Self.tileSize + KitMetrics.tileGap
        )
    }
}

extension KitRow where Trailing == EmptyView {
    init(glyph: KitRowGlyph? = nil, title: String, subtitle: String? = nil, isSubtitleMonospaced: Bool = false) {
        self.init(glyph: glyph, title: title, subtitle: subtitle, isSubtitleMonospaced: isSubtitleMonospaced) {
            EmptyView()
        }
    }
}

extension View {
    func kitRowInset() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 10)
    }
}

struct KitValueRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(palette.textPrimary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
                .foregroundStyle(palette.textSecondary.color)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct KitSearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .foregroundStyle(palette.textPrimary.color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(palette.card.color, in: .rect(cornerRadius: KitRadius.inner, style: .continuous))
    }
}
