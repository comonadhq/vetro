import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct DevicesPane: View {
    let controller: HostSessionController
    let pairDevice: () -> Void
    @State private var pendingRevoke: PairedPeer?

    var body: some View {
        let rows = controller.remoteSetupPairedClients
        KitPage {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "qrcode", tint: .blue),
                    title: HostFunction.pairDevice.title,
                    subtitle: HostFunction.pairDevice.sentence
                ) {
                    Button(HostFunction.pairDevice.title, action: pairDevice)
                        .buttonStyle(.kit(.prominent))
                }
            }
            .home(.pairDevice)
            KitSectionHeader(title: HostFunction.revokeDevice.title)
            KitCard {
                if let message = controller.errorMessage(in: .devices) {
                    KitErrorText(text: message)
                        .padding(.horizontal, KitMetrics.rowInset)
                        .padding(.vertical, 10)
                }
                if let join = controller.remoteSetup.lastJoin {
                    KitRow(glyph: KitRowGlyph(systemImage: "checkmark", tint: .green), title: join.line)
                }
                if rows.isEmpty {
                    KitRow(title: "No paired devices yet.")
                }
                ForEach(rows) { row in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "iphone", tint: .indigo),
                        title: row.deviceName,
                        subtitle: row.nodeName ?? "Not in Tailscale yet",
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
            .home(.revokeDevice)
            KitFooter(
                text: "A revoked device cannot connect until it pairs again. Direct is the fastest path. "
                    + "Peer relay means that another of your devices helps. Relay means that a server of Tailscale "
                    + "helps. Idle means that nothing moves now. Offline means that Tailscale does not see the device."
            )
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
