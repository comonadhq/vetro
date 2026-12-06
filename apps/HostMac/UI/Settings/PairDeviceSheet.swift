import AppKit
import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct PairDeviceSheet: View {
    let controller: HostSessionController
    @State private var isRenewingOffer = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .padding(24)
                .frame(maxWidth: .infinity)
            Divider()
            footer
        }
        .frame(width: 460)
        .background(palette.canvas.color)
        .task(id: offerRenewalKey) {
            isRenewingOffer = true
            await controller.keepPairingOfferFresh()
            if !Task.isCancelled {
                isRenewingOffer = false
            }
        }
    }

    private var offer: ActivePairingOffer? {
        controller.isHosting ? controller.activePairingOffer : nil
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "laptopcomputer.and.iphone")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(palette.textPrimary.color)
                .frame(width: 52)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Pair Device")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
                Text(instruction)
                    .foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var instruction: String {
        switch offer?.mode {
        case .manualDetails:
            "Enter these details in Vetro on your iPhone or iPad."
        case .qrCode, nil:
            "Scan this code with Vetro on your iPhone or iPad."
        }
    }

    @ViewBuilder private var content: some View {
        if !controller.isHosting {
            VStack(spacing: 12) {
                Text("Start hosting to show the pairing code.")
                    .foregroundStyle(palette.textSecondary.color)
                Button(RemoteSetupAction.startHosting.title) {
                    Task { await controller.performRemoteSetupAction(.startHosting) }
                }
                .buttonStyle(.kit(.prominent))
            }
        } else if let offer {
            VStack(spacing: 16) {
                if let sas = offer.pendingManualSAS {
                    sasPrompt(sas)
                }
                switch offer.mode {
                case .qrCode:
                    qrCode(offer)
                    PairingTicketRing(expiresAtUnixSeconds: offer.ticket.expiresAtUnixSeconds)
                case .manualDetails:
                    manualDetails(offer)
                }
            }
        } else if isRenewingOffer {
            ProgressView()
        } else {
            Button("Show QR Code") {
                showOffer(.qrCode)
            }
            .buttonStyle(.kit(.prominent))
        }
    }

    private func qrCode(_ offer: ActivePairingOffer) -> some View {
        VStack(spacing: 14) {
            PairingCodeTile(qrURI: offer.qrURI)
            VStack(spacing: 3) {
                Label(controller.hostDisplayName, systemImage: "desktopcomputer")
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                Text(offer.manualHostAddress)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .textSelection(.enabled)
            }
            Text("Your iPhone or iPad must reach this Mac, on the same network or on your tailnet.")
                .font(.callout)
                .foregroundStyle(palette.textSecondary.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func manualDetails(_ offer: ActivePairingOffer) -> some View {
        KitCard {
            ForEach(offer.manualCopyableEndpoints) { endpoint in
                copyRow(title: endpoint.title, value: endpoint.value)
            }
            copyRow(title: "Public Key", value: offer.manualPublicKey)
            copyRow(title: "One-Time Key", value: offer.manualPreSharedKey)
        }
    }

    private func copyRow(title: String, value: String) -> some View {
        KitRow(title: title, subtitle: value, isSubtitleMonospaced: true) {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
            } label: {
                Label("Copy \(title)", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.kit())
            .help("Copy")
        }
    }

    private func sasPrompt(_ sas: String) -> some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .blue),
                title: "Match code \(sas)?",
                subtitle: "Approve only if your iPhone or iPad shows this code."
            ) {
                HStack(spacing: 8) {
                    Button("Deny") {
                        controller.denyManualSAS()
                    }
                    .buttonStyle(.kit())
                    Button("Approve") {
                        controller.approveManualSAS()
                    }
                    .buttonStyle(.kit(.prominent))
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            switch offer?.mode {
            case .qrCode:
                Button("Show Manual Details") {
                    showOffer(.manualDetails)
                }
                .buttonStyle(.kit())
            case .manualDetails:
                Button("Show QR Code") {
                    showOffer(.qrCode)
                }
                .buttonStyle(.kit())
            case nil:
                EmptyView()
            }
            Spacer()
            Button("Done") {
                dismiss()
            }
            .buttonStyle(.kit(.prominent))
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var offerRenewalKey: String {
        "\(controller.isHosting)-\(controller.activePairingOffer?.ticket.offerID.uuidString ?? "none")"
    }

    private func showOffer(_ mode: PairingChannelMode) {
        Task { _ = try? await controller.beginPairing(mode: mode) }
    }
}
