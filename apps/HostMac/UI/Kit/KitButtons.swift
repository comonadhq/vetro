import SwiftUI

private let palette = KitPalette.standard

enum KitButtonRole: Sendable {
    case standard
    case prominent
    case consent
    case destructive

    var fill: KitButtonFill? {
        switch self {
        case .prominent: .action
        case .consent: .consent
        case .standard, .destructive: nil
        }
    }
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
            .opacity(isEnabled ? 1 : 0.45)
            .fixedSize()
    }

    private var foreground: Color {
        switch role {
        case .standard: palette.textPrimary.color
        case .prominent, .consent: .white
        case .destructive: palette.textDestructive.color
        }
    }

    private var background: Color {
        if let fill = role.fill {
            return fill.color(pressed: isPressed)
        }
        if role == .destructive {
            return KitTint.red.color.opacity(isPressed ? 0.23 : 0.12)
        }
        return isPressed ? palette.divider.color : palette.control.color
    }
}
