import SwiftUI

private let palette = KitPalette.standard

struct KitSheet<Content: View>: View {
    private let titleText: Text
    private let subtitleText: Text?
    private var isBeta = false
    private let onBack: (() -> Void)?
    private let onClose: () -> Void
    private let content: Content

    init(
        title: LocalizedStringResource,
        subtitle: LocalizedStringResource? = nil,
        isBeta: Bool = false,
        onBack: (() -> Void)? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        titleText = Text(title)
        subtitleText = subtitle.map { Text($0) }
        self.isBeta = isBeta
        self.onBack = onBack
        self.onClose = onClose
        self.content = content()
    }

    init(
        verbatimTitle: String,
        subtitle: LocalizedStringResource? = nil,
        onBack: (() -> Void)? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        titleText = Text(verbatim: verbatimTitle)
        subtitleText = subtitle.map { Text($0) }
        self.onBack = onBack
        self.onClose = onClose
        self.content = content()
    }

    init(
        title: LocalizedStringResource,
        verbatimSubtitle: String?,
        onBack: (() -> Void)? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        titleText = Text(title)
        subtitleText = verbatimSubtitle.map { Text(verbatim: $0) }
        self.onBack = onBack
        self.onClose = onClose
        self.content = content()
    }

    init(
        verbatimTitle: String,
        verbatimSubtitle: String?,
        onBack: (() -> Void)? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        titleText = Text(verbatim: verbatimTitle)
        subtitleText = verbatimSubtitle.map { Text(verbatim: $0) }
        self.onBack = onBack
        self.onClose = onClose
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .messagesAtTheBottom()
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
                title.kitBarTitle()
                KitBarButton(kind: .close, action: onClose)
            }
            if let subtitleText {
                subtitleText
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

    @ViewBuilder private var title: some View {
        if isBeta {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    KitBetaMark().hidden()
                    titleText
                    KitBetaMark()
                }
                VStack(spacing: 4) {
                    titleText
                    KitBetaMark()
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            titleText
        }
    }
}

struct KitScrollPage<Content: View>: View {
    private let width: CGFloat
    private let content: Content

    init(width: CGFloat = KitMetrics.sheetWidth, @ViewBuilder content: () -> Content) {
        self.width = width
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KitMetrics.sectionSpacing) {
                content
            }
            .frame(maxWidth: width)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.top, KitMetrics.pageTop)
            .padding(.bottom, KitMetrics.sectionSpacing)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollsToShownFunction()
    }
}

struct KitSection<Content: View>: View {
    private let header: LocalizedStringResource?
    private let note: LocalizedStringResource?
    private let footer: LocalizedStringResource?
    private let content: Content

    init(
        header: LocalizedStringResource? = nil,
        note: LocalizedStringResource? = nil,
        footer: LocalizedStringResource? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.header = header
        self.note = note
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KitMetrics.captionSpacing) {
            if let header {
                KitSectionHeader(title: header)
            }
            if let note {
                KitFooter(text: note)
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

struct KitFieldRow<Field: View>: View {
    private let title: LocalizedStringResource
    private let field: Field

    @Namespace private var labelAndField
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(title: LocalizedStringResource, @ViewBuilder field: () -> Field) {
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
                .accessibilityLabeledPair(role: .label, id: "field", in: labelAndField)
            field
                .multilineTextAlignment(isStacked ? .leading : .trailing)
                .foregroundStyle(palette.textPrimary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(Text(title))
                .accessibilityLabeledPair(role: .content, id: "field", in: labelAndField)
        }
        .font(.body)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
    }
}

enum KitActionRole: Sendable {
    case standard
    case refusal
    case destructive
}

struct KitActionRow: View {
    let title: Text
    let role: KitActionRole
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled

    init(title: LocalizedStringResource, role: KitActionRole = .standard, action: @escaping () -> Void) {
        self.title = Text(title)
        self.role = role
        self.action = action
    }

    init(verbatimTitle: String, action: @escaping () -> Void) {
        title = Text(verbatim: verbatimTitle)
        role = .standard
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            title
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
        case .refusal: palette.textPrimary.color
        case .destructive: palette.textDestructive.color
        }
    }
}

struct KitPrimaryButton: View {
    let title: LocalizedStringResource
    var systemImage: String?
    var role = KitButtonFill.action
    let action: () -> Void

    var body: some View {
        switch role {
        case .action:
            button.buttonStyle(.glassProminent).tint(role.color()).controlSize(.large)
        case .consent:
            button.buttonStyle(ConsentButtonStyle())
        }
    }

    private var button: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label {
                        Text(title)
                    } icon: {
                        Image(systemName: systemImage)
                    }
                } else {
                    Text(title)
                }
            }
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 30)
        }
    }
}

private struct ConsentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .foregroundStyle(isEnabled ? Color.white : palette.textSecondary.color)
            .background(
                isEnabled ? KitButtonFill.consent.color(pressed: configuration.isPressed) : palette.badge.color,
                in: .capsule
            )
            .contentShape(.capsule)
    }
}
