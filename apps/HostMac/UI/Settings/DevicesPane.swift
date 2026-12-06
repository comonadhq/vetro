import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct DevicesPane: View {
    let controller: HostSessionController
    @State private var pendingRevoke: PairedPeer?

    var body: some View {
        let rows = controller.remoteSetupPairedClients
        KitPage {
            KitSectionHeader(title: "Paired Devices")
            KitCard {
                if rows.isEmpty {
                    KitRow(title: "No paired devices yet.")
                }
                ForEach(rows) { row in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "iphone", tint: .indigo),
                        title: row.deviceName,
                        subtitle: row.nodeName ?? "No tailnet name yet",
                        isSubtitleMonospaced: row.nodeName != nil
                    ) {
                        HStack(spacing: 12) {
                            if let pathWord = row.pathWord {
                                Text(pathWord)
                                    .foregroundStyle(palette.textSecondary.color)
                            }
                            Button("Revoke", role: .destructive) {
                                pendingRevoke = controller.pairedPeers.first { $0.publicKeyHex == row.id }
                            }
                            .buttonStyle(.kit(.destructive))
                        }
                    }
                }
            }
            KitFooter(text: "A revoked device cannot connect until it pairs again.")
        }
        .task {
            await controller.followPairedClientPaths()
        }
        .confirmationDialog(
            "Revoke \(pendingRevoke?.name ?? "this device")?",
            isPresented: Binding(
                get: { pendingRevoke != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingRevoke = nil
                    }
                }
            ),
            titleVisibility: .visible,
            presenting: pendingRevoke
        ) { peer in
            Button("Revoke", role: .destructive) {
                Task { try? await controller.revokePeer(peer) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { peer in
            Text("\(peer.name) can no longer connect to this Mac. It must pair again.")
        }
    }
}
