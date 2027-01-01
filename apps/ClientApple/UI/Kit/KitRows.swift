import SwiftUI

private let palette = KitPalette.standard

extension EnvironmentValues {
    @Entry var isKitRowDimmed = false
    @Entry var kitTileColumn: CGFloat?
}

struct KitRowGlyph: Sendable {
    let systemImage: String
    let tint: KitTint
    var artwork: MacAppArtwork?

    @MainActor @ViewBuilder
    func tile(size: CGFloat, isDimmed: Bool = false) -> some View {
        if let artwork {
            MacAppTile(artwork: artwork, size: size)
        } else {
            KitGlyphTile(systemImage: systemImage, tint: isDimmed ? .gray : tint, size: size)
        }
    }
}

struct KitRow<Trailing: View>: View {
    private let glyph: KitRowGlyph?
    private let titleText: Text
    private let subtitleText: Text?
    private var isBeta = false
    private let action: (() -> Void)?
    private let trailing: Trailing

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isKitRowDimmed) private var isDimmed
    @Environment(\.kitTileColumn) private var tileColumn

    init(
        glyph: KitRowGlyph? = nil,
        title: LocalizedStringResource,
        subtitle: LocalizedStringResource? = nil,
        isBeta: Bool = false,
        action: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.glyph = glyph
        titleText = Text(title)
        subtitleText = subtitle.map { Text($0) }
        self.isBeta = isBeta
        self.action = action
        self.trailing = trailing()
    }

    init(
        glyph: KitRowGlyph? = nil,
        verbatimTitle: String,
        subtitle: LocalizedStringResource? = nil,
        action: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.glyph = glyph
        titleText = Text(verbatim: verbatimTitle)
        subtitleText = subtitle.map { Text($0) }
        self.action = action
        self.trailing = trailing()
    }

    init(
        glyph: KitRowGlyph? = nil,
        title: LocalizedStringResource,
        verbatimSubtitle: String?,
        isBeta: Bool = false,
        action: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.glyph = glyph
        titleText = Text(title)
        subtitleText = verbatimSubtitle.map { Text(verbatim: $0) }
        self.isBeta = isBeta
        self.action = action
        self.trailing = trailing()
    }

    init(
        glyph: KitRowGlyph? = nil,
        verbatimTitle: String,
        verbatimSubtitle: String?,
        action: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.glyph = glyph
        titleText = Text(verbatim: verbatimTitle)
        subtitleText = verbatimSubtitle.map { Text(verbatim: $0) }
        self.action = action
        self.trailing = trailing()
    }

    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    row
                }
                .buttonStyle(.plain)
            } else {
                row
            }
        }
        .containerValue(
            \.kitDividerLeading,
            glyph == nil || dynamicTypeSize.isAccessibilitySize
                ? KitMetrics.rowInset : KitMetrics.rowInset + (tileColumn ?? tileSize) + KitMetrics.tileGap
        )
    }

    private var row: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    if glyph != nil || Trailing.self != EmptyView.self {
                        HStack(spacing: KitMetrics.tileGap) {
                            tile(size: min(tileSize, KitMetrics.largestTile))
                            Spacer(minLength: 0)
                            trailing
                        }
                    }
                    texts
                }
            } else {
                HStack(spacing: KitMetrics.tileGap) {
                    tile(size: tileSize).frame(width: tileColumn)
                    texts
                    trailing
                }
            }
        }
        .font(.body)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(.rect)
    }

    @ViewBuilder
    private func tile(size: CGFloat) -> some View {
        if let glyph {
            glyph.tile(size: size, isDimmed: isDimmed)
                .opacity(isDimmed ? 0.5 : 1)
        }
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isBeta {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        title
                        KitBetaMark()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        KitBetaMark()
                    }
                }
            } else {
                title
            }
            if let subtitleText {
                subtitleText
                    .kitType(.detail)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: some View {
        titleText
            .foregroundStyle(isDimmed ? palette.textSecondary.color : palette.textPrimary.color)
    }
}

extension KitRow where Trailing == EmptyView {
    init(
        glyph: KitRowGlyph? = nil,
        title: LocalizedStringResource,
        subtitle: LocalizedStringResource? = nil,
        isBeta: Bool = false,
        action: (() -> Void)? = nil
    ) {
        self.init(glyph: glyph, title: title, subtitle: subtitle, isBeta: isBeta, action: action) {
            EmptyView()
        }
    }

    init(
        glyph: KitRowGlyph? = nil,
        verbatimTitle: String,
        subtitle: LocalizedStringResource? = nil,
        action: (() -> Void)? = nil
    ) {
        self.init(glyph: glyph, verbatimTitle: verbatimTitle, subtitle: subtitle, action: action) {
            EmptyView()
        }
    }

    init(
        glyph: KitRowGlyph? = nil,
        title: LocalizedStringResource,
        verbatimSubtitle: String?,
        action: (() -> Void)? = nil
    ) {
        self.init(glyph: glyph, title: title, verbatimSubtitle: verbatimSubtitle, action: action) {
            EmptyView()
        }
    }

    init(
        glyph: KitRowGlyph? = nil,
        verbatimTitle: String,
        verbatimSubtitle: String?,
        action: (() -> Void)? = nil
    ) {
        self.init(glyph: glyph, verbatimTitle: verbatimTitle, verbatimSubtitle: verbatimSubtitle, action: action) {
            EmptyView()
        }
    }
}

struct KitChoiceRow: View {
    let glyph: KitRowGlyph
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        KitRow(glyph: glyph, verbatimTitle: title, verbatimSubtitle: nil, action: action) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.textAction.color)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

struct KitChevron: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(palette.textSecondary.color)
            .accessibilityHidden(true)
    }
}

struct KitMenuChevron: View {
    var body: some View {
        Image(systemName: "chevron.up.chevron.down")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(palette.textSecondary.color)
            .accessibilityHidden(true)
    }
}

struct KitValueRow: View {
    private let titleText: Text
    private let valueText: Text

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(title: LocalizedStringResource, value: LocalizedStringResource) {
        titleText = Text(title)
        valueText = Text(value)
    }

    init(title: LocalizedStringResource, verbatimValue: String) {
        titleText = Text(title)
        valueText = Text(verbatim: verbatimValue)
    }

    init(verbatimTitle: String, value: LocalizedStringResource) {
        titleText = Text(verbatim: verbatimTitle)
        valueText = Text(value)
    }

    init(verbatimTitle: String, verbatimValue: String) {
        titleText = Text(verbatim: verbatimTitle)
        valueText = Text(verbatim: verbatimValue)
    }

    var body: some View {
        let textLayout = kitRowLayout(for: dynamicTypeSize)
        textLayout {
            titleText
                .frame(maxWidth: .infinity, alignment: .leading)
            valueText
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
        }
        .font(.body)
        .foregroundStyle(palette.textPrimary.color)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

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

func kitRowLayout(for dynamicTypeSize: DynamicTypeSize) -> AnyLayout {
    dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        : AnyLayout(HStackLayout(spacing: 8))
}
