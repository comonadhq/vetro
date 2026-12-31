import SwiftUI

private let palette = KitPalette.standard

enum KitMetrics {
    static let cardRadius = KitRadius.outer
    static let rowInset: CGFloat = 14
    static let tileGap: CGFloat = 10
    static let pageInset: CGFloat = 24
    static let pageWidth: CGFloat = 640
}

extension ContainerValues {
    @Entry var kitDividerLeading: CGFloat = KitMetrics.rowInset
}

struct KitPage<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    @Environment(\.shownHostFunction) private var shown

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    content
                }
                .frame(maxWidth: KitMetrics.pageWidth, alignment: .leading)
                .padding(KitMetrics.pageInset)
                .frame(maxWidth: .infinity)
            }
            .task(id: shown.wrappedValue) {
                if let function = shown.wrappedValue {
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo(function.id, anchor: .top)
                }
            }
        }
        .background(palette.canvas.color)
    }
}

extension View {
    func kitWindow(width: CGFloat, height: CGFloat? = nil) -> some View {
        padding(KitMetrics.pageInset)
            .frame(width: width, height: height, alignment: .topLeading)
            .foregroundStyle(palette.textPrimary.color)
            .background(palette.canvas.color)
            .tint(KitTint.blue.color)
    }
}

struct KitCard<Content: View>: View {
    private let content: Content
    @Environment(\.pixelLength) private var pixelLength

    private let reflectsPointer: Bool

    init(reflectsPointer: Bool = false, @ViewBuilder content: () -> Content) {
        self.reflectsPointer = reflectsPointer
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
        .background(palette.card.color, in: .rect(cornerRadius: KitRadius.outer, style: .continuous))
        .modifier(KitCardRim(enabled: reflectsPointer))
        .padding(.bottom, 12)
    }
}

private struct KitCardRim: ViewModifier {
    let enabled: Bool
    @Environment(\.vetroOptics) private var optics
    @State private var pointer: CGPoint?

    func body(content: Content) -> some View {
        if enabled {
            content.overlay {
                if optics.glass, optics.motion == .full, let pointer {
                    VetroOpticalEdge(outline: RoundedRectangle(cornerRadius: KitRadius.outer), highlight: pointer)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case let .active(point) where optics.glass && optics.motion == .full: pointer = point
                default: pointer = nil
                }
            }
            .onChange(of: optics) { pointer = nil }
        } else {
            content
        }
    }
}

struct KitSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .kitType(.section)
            .foregroundStyle(palette.textPrimary.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

struct KitFooter: View {
    let text: String

    var body: some View {
        Text(text)
            .kitType(.note)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.bottom, 12)
    }
}

struct KitErrorText: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .kitType(.note)
            .foregroundStyle(palette.textDestructive.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
