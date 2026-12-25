import SwiftUI

private let palette = KitPalette.standard

struct KitBanner<Icon: View, Message: View, Actions: View>: View {
    @ViewBuilder let icon: Icon
    @ViewBuilder let message: Message
    @ViewBuilder let actions: Actions

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    parts(in: HStackLayout(spacing: 4))
                    parts(in: VStackLayout(alignment: .trailing, spacing: 8))
                }
            } else {
                parts(in: HStackLayout(spacing: 4))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .glassEffect(.regular.tint(palette.barButton.color), in: .rect(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private func parts(in layout: some Layout) -> some View {
        layout {
            HStack(spacing: 10) {
                icon
                    .accessibilityHidden(true)
                message
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            actions
        }
    }
}

struct KitBannerSymbol: View {
    let systemImage: String
    var tint = KitTint.blue

    var body: some View {
        Image(systemName: systemImage)
            .foregroundStyle(tint.color)
    }
}

struct KitBannerButton: View {
    let title: LocalizedStringResource
    var tint = palette.textAction.color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
