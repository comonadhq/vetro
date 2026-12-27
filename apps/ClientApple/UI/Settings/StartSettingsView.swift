import SwiftUI

struct StartSettingsView: View {
    let store: WorkspaceStore

    private var choices: StartChoices {
        store.startChoices
    }

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    private var ownStarts: Int {
        store.pairedHosts.count { choices.macs[$0.publicKeyHex]?.isOwn == true }
    }

    var body: some View {
        KitScrollPage {
            KitCard {
                KitRow(glyph: KitRowGlyph(systemImage: "play.fill", tint: .green), title: sentence)
            }
            .accessibilityIdentifier("start.sentence")
            KitSection(header: VetroFunction.startOpen.title) {
                openRow(
                    .lastUsed,
                    title: String(localized: "The Mac That You Left Open"),
                    glyph: KitRowGlyph(systemImage: "clock.arrow.circlepath", tint: .green)
                )
                openRow(
                    .list,
                    title: String(localized: "The List of Your Macs"),
                    glyph: KitRowGlyph(systemImage: "list.bullet", tint: .green)
                )
                ForEach(store.pairedHosts) { host in
                    openRow(
                        .mac(publicKeyHex: host.publicKeyHex),
                        title: host.hostName,
                        glyph: store.macGlyph(for: host, tint: .green)
                    )
                }
            }
            .home(.startOpen)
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
            KitSection(header: VetroFunction.startView.title, footer: footer) {
                ForEach(StartView.allCases) { view in
                    KitChoiceRow(
                        glyph: KitRowGlyph(systemImage: view.systemImage, tint: .orange),
                        title: String(localized: view.title),
                        isSelected: choices.setup.view == view
                    ) { store.changeStart { $0.setup.view = view } }
                }
            }
            .home(.startView)
        }
    }

    private var sentence: LocalizedStringResource {
        let name = store.pairedHosts.first { choices.open == .mac(publicKeyHex: $0.publicKeyHex) }?.hostName
        return StartSentence(setup: choices.firstSetup, isPad: isPad).opening(choices.open, macName: name)
    }

    private var footer: LocalizedStringResource? {
        ownStarts > 0 ? "A Mac with its own choice keeps it. Change it in Mac Details." : nil
    }

    private func openRow(_ open: StartOpen, title: String, glyph: KitRowGlyph) -> some View {
        KitChoiceRow(
            glyph: glyph,
            title: title,
            isSelected: choices.open == open
        ) { store.changeStart { $0.open = open } }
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
