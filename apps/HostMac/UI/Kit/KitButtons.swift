import SwiftUI

private let palette = KitPalette.standard

enum KitButtonRole: Sendable {
    case standard
    case prominent
    case destructive
}

struct KitButtonStyle: ButtonStyle {
    let role: KitButtonRole

    func makeBody(configuration: Configuration) -> some View {
        KitButtonLabel(role: role, isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

extension ButtonStyle where Self == KitButtonStyle {
    static func kit(_ role: KitButtonRole = .standard) -> KitButtonStyle {
        KitButtonStyle(role: role)
    }
}

private struct KitButtonLabel<Label: View>: View {
    let role: KitButtonRole
    let isPressed: Bool
    @ViewBuilder let label: Label
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .font(.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(background, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (isPressed ? 0.7 : 1) : 0.45)
            .fixedSize()
    }

    private var foreground: Color {
        switch role {
        case .standard: palette.textPrimary.color
        case .prominent: .white
        case .destructive: palette.textDestructive.color
        }
    }

    private var background: Color {
        switch role {
        case .standard: palette.control.color
        case .prominent: KitTint.blue.color
        case .destructive: KitTint.red.color.opacity(0.16)
        }
    }
}
