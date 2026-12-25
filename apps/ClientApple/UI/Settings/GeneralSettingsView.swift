import SwiftUI

private let palette = KitPalette.standard

struct GeneralSettingsView: View {
    @AppStorage(ClientAppearancePreference.storageKey) private var appearanceRawValue = ClientAppearancePreference
        .system.rawValue

    private var selection: ClientAppearancePreference {
        ClientAppearancePreference(rawValue: appearanceRawValue) ?? .system
    }

    var body: some View {
        KitScrollPage {
            KitSection(
                header: VetroFunction.appearance.title,
                footer: "System matches your device light and dark appearance automatically."
            ) {
                ForEach(ClientAppearancePreference.allCases) { option in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: glyphName(for: option), tint: tint(for: option)),
                        title: option.title,
                        action: { appearanceRawValue = option.rawValue },
                        trailing: {
                            if selection == option {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(palette.textAction.color)
                                    .accessibilityLabel("Selected")
                            }
                        }
                    )
                }
            }
            .home(.appearance)
        }
    }

    private func glyphName(for option: ClientAppearancePreference) -> String {
        switch option {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }

    private func tint(for option: ClientAppearancePreference) -> KitTint {
        switch option {
        case .system: .gray
        case .light: .orange
        case .dark: .indigo
        }
    }
}
