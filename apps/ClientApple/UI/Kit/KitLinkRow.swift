import SwiftUI

private let palette = KitPalette.standard

struct KitChevron: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(palette.textSecondary.color)
            .accessibilityHidden(true)
    }
}

struct KitLinkRow: View {
    let glyph: KitRowGlyph
    let title: LocalizedStringResource
    let sentence: LocalizedStringResource
    var value: LocalizedStringResource?
    let action: () -> Void

    var body: some View {
        KitRow(glyph: glyph, title: title, subtitle: sentence, action: action) {
            HStack(spacing: 8) {
                if let value {
                    Text(value)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                }
                KitChevron()
            }
        }
    }
}

struct KitSwitchRow: View {
    let glyph: KitRowGlyph
    let title: LocalizedStringResource
    let sentence: LocalizedStringResource
    @Binding var isOn: Bool

    var body: some View {
        KitRow(glyph: glyph, title: title, subtitle: sentence) {
            Toggle(isOn: $isOn) { Text(title) }
                .labelsHidden()
        }
        .accessibilityRepresentation {
            Toggle(isOn: $isOn) { Text(title) }
                .accessibilityHint(Text(sentence))
        }
    }
}
