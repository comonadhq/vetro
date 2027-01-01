import SwiftUI

private let palette = KitPalette.standard

struct FanRow: View {
    let title: LocalizedStringResource
    var detail: Text?
    let systemImage: String
    var accessory: String?
    var symbolInk = palette.textAction.color
    let stacks: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Group {
            if stacks {
                VStack(alignment: .leading, spacing: 1) {
                    FanStackedLabel(title: title, systemImage: systemImage, accessory: accessory)
                    detailLine
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: systemImage)
                        .foregroundStyle(isEnabled ? symbolInk : palette.textSecondary.color)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        detailLine
                    }
                    Spacer(minLength: 0)
                    if let accessory {
                        Image(systemName: accessory)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.textSecondary.color)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .font(.body.weight(.medium))
        .foregroundStyle(isEnabled ? palette.textPrimary.color : palette.textSecondary.color)
        .padding(.horizontal, stacks ? 6 : 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder private var detailLine: some View {
        if let detail, !dynamicTypeSize.isAccessibilitySize {
            detail
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct FanNote: View {
    let text: LocalizedStringResource

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if !dynamicTypeSize.isAccessibilitySize {
            Text(text)
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .accessibilityHidden(true)
        }
    }
}
