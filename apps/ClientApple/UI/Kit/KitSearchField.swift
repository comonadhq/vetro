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

struct KitSearchField: View {
    let prompt: LocalizedStringResource
    let identifier: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
            TextField(text: $text) { Text(prompt) }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.textSecondary.color)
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
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(
                colors: [palette.canvas.color.opacity(0), palette.canvas.color],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.4)
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }
}
