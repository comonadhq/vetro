import SwiftUI

private let palette = KitPalette.standard

struct GeneralSettingsView: View {
    var store: WorkspaceStore?
    @AppStorage(ClientAppearancePreference.storageKey) private var appearanceRawValue = ClientAppearancePreference
        .system.rawValue
    @AppStorage(ClientAudioPreference.storageKey) private var storedAudioEnabled = false
    @AppStorage(ClientClipboardPreference.storageKey) private var storedClipboardSyncEnabled = false

    private var selection: ClientAppearancePreference {
        ClientAppearancePreference(rawValue: appearanceRawValue) ?? .system
    }

    private var audioEnabledBinding: Binding<Bool> {
        Binding(
            get: { store?.isAudioEnabled ?? storedAudioEnabled },
            set: { next in
                storedAudioEnabled = next
                if let store {
                    Task { await store.setAudioEnabled(next) }
                }
            }
        )
    }

    private var clipboardSyncBinding: Binding<Bool> {
        Binding(
            get: { store?.isClipboardSyncEnabled ?? storedClipboardSyncEnabled },
            set: { next in
                storedClipboardSyncEnabled = next
                if let store {
                    Task { await store.setClipboardSyncEnabled(next) }
                }
            }
        )
    }

    var body: some View {
        KitScrollPage {
            KitSection(
                header: "Appearance",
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
            KitSection(
                header: "Audio",
                footer: "Play Mac audio while Vetro is open in the foreground."
            ) {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "speaker.wave.2.fill", tint: .blue),
                    title: "Mac Audio",
                    trailing: {
                        Toggle("Mac Audio", isOn: audioEnabledBinding)
                            .labelsHidden()
                            .accessibilityIdentifier("settings.macAudioToggle")
                    }
                )
            }
            KitSection(
                header: "Clipboard",
                footer: """
                Receive Mac clipboard copies while active and unlocked. \
                Send from this device only when tapped.
                """
            ) {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "doc.on.clipboard.fill", tint: .teal),
                    title: "Clipboard Sync",
                    trailing: {
                        Toggle("Clipboard Sync", isOn: clipboardSyncBinding)
                            .labelsHidden()
                            .accessibilityIdentifier("settings.clipboardSyncToggle")
                    }
                )
            }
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
