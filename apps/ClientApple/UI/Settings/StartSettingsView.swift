import SwiftUI

struct StartSettingsView: View {
    let store: WorkspaceStore
    let onOpenScreen: () -> Void

    private var choices: StartChoices {
        store.startChoices
    }

    private var chosenMac: PairedHostRecord? {
        store.pairedHosts.first { choices.open == .mac(publicKeyHex: $0.publicKeyHex) }
    }

    private var sentence: LocalizedStringResource? {
        StartSentence(setup: choices.firstSetup).opening(choices.open, macName: chosenMac?.hostName)
    }

    var body: some View {
        KitScrollPage {
            KitSection(header: VetroFunction.startOpen.title, footer: sentence) {
                openRow(.lastUsed, title: String(localized: "The Last Mac"), systemImage: "clock.arrow.circlepath")
                openRow(.list, title: String(localized: "The List of Macs"), systemImage: "list.bullet")
                if store.pairedHosts.count > 1 || chosenMac != nil {
                    macRow
                }
            }
            .home(.startOpen)
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "rectangle.split.1x2.fill", tint: .blue),
                    title: SettingsDestination.startScreen.pageTitle,
                    action: onOpenScreen,
                    trailing: {
                        HStack(spacing: 8) {
                            Text(choices.setup == StartSetup() ? "Off" : "On")
                                .foregroundStyle(KitPalette.standard.textSecondary.color)
                            KitChevron()
                        }
                    }
                )
                .accessibilityIdentifier("start.screen")
            }
        }
    }

    private var macRow: some View {
        Menu {
            Picker("Always the Same Mac", selection: Binding(
                get: { choices.open },
                set: { open in store.changeStart { $0.open = open } }
            )) {
                ForEach(store.pairedHosts) { host in
                    Text(verbatim: host.hostName).tag(StartOpen.mac(publicKeyHex: host.publicKeyHex))
                }
            }
        } label: {
            KitRow(
                glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .green),
                title: "Always the Same Mac",
                trailing: {
                    HStack(spacing: 8) {
                        if let chosenMac {
                            Text(verbatim: chosenMac.hostName)
                                .foregroundStyle(KitPalette.standard.textSecondary.color)
                        }
                        KitMenuChevron()
                    }
                }
            )
        }
        .accessibilityIdentifier("start.mac")
    }

    private func openRow(_ open: StartOpen, title: String, systemImage: String) -> some View {
        KitChoiceRow(
            glyph: KitRowGlyph(systemImage: systemImage, tint: .green),
            title: title,
            isSelected: choices.open == open
        ) { store.changeStart { $0.open = open } }
    }
}

struct StartScreenSettingsView: View {
    let store: WorkspaceStore

    private var choices: StartChoices {
        store.startChoices
    }

    private var hasOwnStart: Bool {
        store.pairedHosts.contains { choices.macs[$0.publicKeyHex]?.isOwn == true }
    }

    var body: some View {
        KitScrollPage {
            KitSection(header: VetroFunction.startFinger.title) {
                ForEach(StartFinger.allCases) { finger in
                    KitChoiceRow(
                        glyph: KitRowGlyph(systemImage: finger.systemImage, tint: .blue),
                        title: String(localized: finger.title),
                        isSelected: choices.setup.finger == finger
                    ) { store.changeStart { $0.setup.finger = finger } }
                }
            }
            .home(.startFinger)
            KitSection(header: VetroFunction.startView.title, footer: hardwareNote) {
                ForEach(StartView.allCases) { view in
                    KitChoiceRow(
                        glyph: KitRowGlyph(systemImage: view.systemImage, tint: .blue),
                        title: String(localized: view.title),
                        isSelected: choices.setup.view == view
                    ) { store.changeStart { $0.setup.view = view } }
                }
            }
            .home(.startView)
            if hasOwnStart {
                KitFooter(text: "A Mac with its own choice keeps it. Change it in Mac Details.")
            }
        }
    }

    private var hardwareNote: LocalizedStringResource {
        UIDevice.current.userInterfaceIdiom == .pad
            ? "With a hardware keyboard or a mouse, Vetro shows the full picture."
            : "With a hardware keyboard or in landscape, Vetro shows the full picture."
    }
}

private extension StartFinger {
    var systemImage: String {
        switch self {
        case .lastUsed: "clock.arrow.circlepath"
        case .pointer: VetroFunction.pointer.glyph.systemImage
        case .touch: VetroFunction.touch.glyph.systemImage
        }
    }
}

private extension StartView {
    var systemImage: String {
        switch self {
        case .lastUsed: "clock.arrow.circlepath"
        case .split: VetroFunction.splitView.glyph.systemImage
        case .full: "rectangle.fill"
        }
    }
}
