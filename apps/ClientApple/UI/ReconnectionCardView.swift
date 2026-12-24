import SwiftUI

struct ReconnectionCardView: View {
    let store: WorkspaceStore

    var body: some View {
        let status = store.failoverStatus
        KitCard {
            KitRow(glyph: glyph, title: status.titleText, subtitle: status.detailText) {
                if status.isReconnecting {
                    ProgressView()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(status.titleText))
            .accessibilityValue(Text(status.detailText))
            .accessibilityIdentifier("lobby.reconnection")
            KitActionRow(title: "Cancel", role: .destructive) {
                store.stopReconnecting()
            }
            .accessibilityIdentifier("lobby.reconnection.cancel")
        }
        .kitSpeaking(glyph == nil ? [] : [status.titleText, status.detailText])
    }

    private var glyph: KitRowGlyph? {
        store.failoverStatus.isReconnecting ? nil : KitRowGlyph(systemImage: "wifi.slash", tint: .orange)
    }
}
