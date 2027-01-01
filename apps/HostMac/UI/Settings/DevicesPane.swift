import NetworkAdapters
import SwiftUI

struct DevicesPane: View {
    let controller: HostSessionController
    let pairDevice: () -> Void
    @State private var pendingRemoval: PairedPeer?

    var body: some View {
        let rows = controller.remoteSetupPairedClients
        let connectedID = controller.activeSessionWelcomeSent ? controller.activePeerPublicKey?.hexString : nil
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
                    KitRow(title: controller.emptyDevicesLine)
                }
                ForEach(rows) { row in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: row.symbol, tint: .indigo),
                        title: row.deviceName,
                        subtitle: row.line(isConnected: row.id == connectedID)
                    ) {
                        Button("Remove…") {
                            pendingRemoval = controller.pairedPeers.first { $0.publicKeyHex == row.id }
                        }
                        .buttonStyle(.kit())
                        .accessibilityLabel("Remove \(row.deviceName)")
                    }
                    .help(row.detail ?? "")
                }
            }
            .home(.revokeDevice)
            KitFooter(text: "A removed device must pair again.")
        }
        .task {
            await controller.followPairedClientPaths()
        }
        .confirmationDialog(
            "Remove \(pendingRemoval?.name ?? "this device")?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingRemoval = nil
                    }
                }
            ),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { peer in
            Button("Remove", role: .destructive) {
                Task { try? await controller.revokePeer(peer) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { peer in
            Text("\(peer.name) can no longer connect to this Mac. To use it again, pair it again.")
        }
    }
}
