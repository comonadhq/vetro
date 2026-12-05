import SwiftUI

private let palette = KitPalette.standard

enum KitRowTrailing: Equatable, Sendable {
    case none
    case value(String)
    case badge(Int)
}

struct KitGlyphRow: View {
    let systemImage: String
    let tint: KitTint
    let title: String
    var trailing: KitRowTrailing = .none

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let textLayout = kitRowLayout(for: dynamicTypeSize)
        HStack(spacing: KitMetrics.tileGap) {
            KitGlyphTile(systemImage: systemImage, tint: tint, size: tileSize)
            textLayout {
                Text(title)
                    .foregroundStyle(palette.textPrimary.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailingView
            }
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
        }
        .font(.body)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .containerValue(\.kitDividerLeading, KitMetrics.rowInset + tileSize + KitMetrics.tileGap)
    }

    @ViewBuilder private var trailingView: some View {
        switch trailing {
        case .none:
            EmptyView()
        case let .value(text):
            Text(text)
                .foregroundStyle(palette.textSecondary.color)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        case let .badge(count):
            Text(count, format: .number)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(palette.textBadge.color)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .frame(minWidth: 28)
                .background(palette.badge.color, in: .capsule)
        }
    }
}

struct KitValueRow: View {
    let title: String
    let value: String

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let textLayout = kitRowLayout(for: dynamicTypeSize)
        textLayout {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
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

private struct KitGlyphTile: View {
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

private func kitRowLayout(for dynamicTypeSize: DynamicTypeSize) -> AnyLayout {
    dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        : AnyLayout(HStackLayout(spacing: 8))
}
