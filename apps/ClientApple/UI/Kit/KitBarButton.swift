import SwiftUI

private let palette = KitPalette.standard

enum KitBarButtonKind: CaseIterable, Sendable {
    case close
    case back
    case settings
    case addMac

    var systemImage: String {
        switch self {
        case .close: "xmark"
        case .back: "chevron.backward"
        case .settings: "gearshape"
        case .addMac: "plus"
        }
    }

    var label: LocalizedStringResource {
        switch self {
        case .close: "Close"
        case .back: "Back"
        case .settings: "Settings"
        case .addMac: "Add Mac"
        }
    }
}

struct KitBarButton: View {
    static let diameter: CGFloat = 44

    let kind: KitBarButtonKind
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: kind.systemImage)
                .font(.system(size: Self.diameter * 0.4, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: Self.diameter, height: Self.diameter)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .accessibilityLabel(Text(kind.label))
        .accessibilityShowsLargeContentViewer {
            Label {
                Text(kind.label)
            } icon: {
                Image(systemName: kind.systemImage)
            }
        }
    }
}

extension View {
    func kitBarTitle() -> some View {
        font(.headline)
            .foregroundStyle(palette.textPrimary.color)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }
}
