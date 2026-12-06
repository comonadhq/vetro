import SwiftUI

private let palette = KitPalette.standard

struct KitSheet<Content: View>: View {
    private let title: String
    private let subtitle: String?
    private let onBack: (() -> Void)?
    private let onClose: () -> Void
    private let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        onBack: (() -> Void)? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onBack = onBack
        self.onClose = onClose
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(palette.canvas.color.ignoresSafeArea())
        .presentationBackground(palette.canvas.color)
    }

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                if let onBack {
                    KitBarButton(kind: .back, action: onBack)
                } else {
                    KitBarButton(kind: .back) {}
                        .hidden()
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                KitBarButton(kind: .close, action: onClose)
            }
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, KitMetrics.rowInset)
            }
        }
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.top, KitMetrics.rowInset)
        .padding(.bottom, 12)
    }
}

struct KitScrollPage<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                content
            }
            .frame(maxWidth: KitMetrics.sheetWidth)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

struct KitSection<Content: View>: View {
    private let header: String?
    private let footer: String?
    private let content: Content

    init(header: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.header = header
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let header {
                KitSectionHeader(title: header)
            }
            KitCard {
                content
            }
            if let footer {
                KitFooter(text: footer)
            }
        }
    }
}

struct KitRowGlyph: Sendable {
    let systemImage: String
    let tint: KitTint
}

struct KitRow<Trailing: View>: View {
    private let glyph: KitRowGlyph?
    private let title: String
    private let subtitle: String?
    private let action: (() -> Void)?
    private let trailing: Trailing

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52

    init(
        glyph: KitRowGlyph? = nil,
        title: String,
        subtitle: String? = nil,
        action: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.glyph = glyph
        self.title = title
        self.subtitle = subtitle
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
            glyph == nil ? KitMetrics.rowInset : KitMetrics.rowInset + tileSize + KitMetrics.tileGap
        )
    }

    private var row: some View {
        HStack(spacing: KitMetrics.tileGap) {
            if let glyph {
                KitGlyphTile(systemImage: glyph.systemImage, tint: glyph.tint, size: tileSize)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(palette.textPrimary.color)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .font(.body)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(.rect)
    }
}

extension KitRow where Trailing == EmptyView {
    init(glyph: KitRowGlyph? = nil, title: String, subtitle: String? = nil, action: (() -> Void)? = nil) {
        self.init(glyph: glyph, title: title, subtitle: subtitle, action: action) {
            EmptyView()
        }
    }
}

struct KitFieldRow<Field: View>: View {
    private let title: String
    private let field: Field

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(title: String, @ViewBuilder field: () -> Field) {
        self.title = title
        self.field = field()
    }

    var body: some View {
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let textLayout = kitRowLayout(for: dynamicTypeSize)
        textLayout {
            Text(title)
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: !isStacked, vertical: true)
                .accessibilityHidden(true)
            field
                .multilineTextAlignment(isStacked ? .leading : .trailing)
                .foregroundStyle(palette.textPrimary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(title)
        }
        .font(.body)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
    }
}

enum KitActionRole: Sendable {
    case standard
    case destructive
}

struct KitActionRow: View {
    let title: String
    var role: KitActionRole = .standard
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body)
                .foregroundStyle(foreground)
                .multilineTextAlignment(.center)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: minHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var foreground: Color {
        guard isEnabled else {
            return palette.textSecondary.color
        }
        return switch role {
        case .standard: palette.textAction.color
        case .destructive: palette.textDestructive.color
        }
    }
}

struct KitPrimaryButton: View {
    let title: String
    var systemImage: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                } else {
                    Text(title)
                }
            }
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(.glassProminent)
        .tint(KitTint.blue.color)
        .controlSize(.large)
    }
}
