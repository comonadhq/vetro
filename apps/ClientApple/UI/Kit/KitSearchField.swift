import SwiftUI

private let palette = KitPalette.standard

struct KitNoResults: View {
    let query: String

    var body: some View {
        KitCard {
            Text("No Results for “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”")
                .font(.body)
                .foregroundStyle(palette.textSecondary.color)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.vertical, 24)
        }
    }
}

struct KitFieldSymbol: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.body.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .foregroundStyle(palette.textSecondary.color)
    }
}

struct KitSearchField: View {
    let prompt: LocalizedStringResource
    let identifier: String
    @Binding var text: String
    var edge = VerticalEdge.bottom

    var body: some View {
        HStack(spacing: 10) {
            KitFieldSymbol(systemImage: "magnifyingglass")
                .accessibilityHidden(true)
            TextField(text: $text) { Text(prompt) }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isSearchField)
                .accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    KitFieldSymbol(systemImage: "xmark.circle.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, text.isEmpty ? 14 : 0)
        .frame(minHeight: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
        .background {
            if edge == .top {
                Capsule().fill(palette.canvas.color)
            }
        }
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background {
            if edge == .bottom {
                KitBottomEdge()
            }
        }
    }
}

struct KitBottomEdge: View {
    private static let fadeHeight: CGFloat = 28

    var fades = true

    var body: some View {
        palette.canvas.color
            .overlay(alignment: .top) {
                if fades {
                    LinearGradient(
                        colors: [palette.canvas.color.opacity(0), palette.canvas.color],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: Self.fadeHeight)
                    .offset(y: -Self.fadeHeight)
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
