import SwiftUI

private let palette = KitPalette.standard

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
