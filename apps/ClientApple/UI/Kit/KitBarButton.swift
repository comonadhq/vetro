import SwiftUI

private let palette = KitPalette.standard

enum KitBarButtonKind: Sendable {
    case close
    case back

    var systemImage: String {
        switch self {
        case .close: "xmark"
        case .back: "chevron.backward"
        }
    }

    var label: LocalizedStringResource {
        switch self {
        case .close: "Close"
        case .back: "Back"
        }
    }
}

struct KitBarButton: View {
    let kind: KitBarButtonKind
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 44

    var body: some View {
        Button(action: action) {
            Image(systemName: kind.systemImage)
                .font(.system(size: diameter * 0.4, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: diameter, height: diameter)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .accessibilityLabel(Text(kind.label))
    }
}
