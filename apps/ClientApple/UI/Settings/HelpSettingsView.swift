import SwiftUI

struct HelpSettingsView: View {
    let store: WorkspaceStore
    let onCheckConnection: (PairedHostRecord) -> Void
    let onOpenDiagnostics: () -> Void

    var body: some View {
        KitScrollPage {
            if !store.pairedHosts.isEmpty {
                KitSection(header: VetroFunction.connectionCheck.title, footer: "Tests each way to a Mac.") {
                    ForEach(store.pairedHosts) { host in
                        KitRow(
                            glyph: store.macGlyph(for: host),
                            verbatimTitle: host.hostName,
                            action: { onCheckConnection(host) },
                            trailing: { KitChevron() }
                        )
                    }
                }
            }
            KitCard {
                ForEach(ClientLegalLinks.settingsHelpLinks) { link in
                    ClientLegalLinkRow(link: link)
                }
            }
            .home(.getHelp)
            KitCard {
                KitRow(
                    title: SettingsDestination.diagnostics.pageTitle,
                    subtitle: "Numbers that help when you write to us.",
                    action: onOpenDiagnostics,
                    trailing: { KitChevron() }
                )
                .accessibilityIdentifier("settings.diagnostics")
            }
        }
    }
}
