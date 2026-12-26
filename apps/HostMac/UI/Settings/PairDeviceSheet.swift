import AppKit
import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct PairDeviceSheet: View {
    let controller: HostSessionController
    @State private var isRenewingOffer = true
    @State private var pairingFailure: String?
    @State private var requestedMode: PairingChannelMode?
    @State private var renewalRequestNonce: UInt64 = 0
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
            do {
                try await controller.keepPairingOfferFresh(preferredMode: requestedMode)
            } catch {
                if !Task.isCancelled {
                    pairingFailure = Self.failureLine(for: error)
                }
            }
            if !Task.isCancelled {
                isRenewingOffer = false
            }
        }
        .task {
            await controller.beginSharingSetupWork(.pairing)
        }
        .onChange(of: controller.activePairingOffer?.ticket.offerID) {
            if controller.activePairingOffer != nil {
                pairingFailure = nil
            }
        }
        .onDisappear {
            controller.dismissPairingOffer()
        }
    }

    private var offer: ActivePairingOffer? {
        controller.isHosting && controller.shownDevices.isReadable ? controller.activePairingOffer : nil
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "laptopcomputer.and.iphone")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(palette.textPrimary.color)
                .frame(width: 52)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(controller.hasPairedNewDevice ? "Your Device Is Paired" : "Pair Device")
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
        guard !controller.hasPairedNewDevice else {
            return "Practice in this field from your iPhone or iPad. Vetro does not keep the text."
        }
        guard controller.shownDevices.isReadable else {
            return controller.shownDevices == .unread
                ? controller.emptyDevicesLine
                : "This Mac cannot pair a device now."
        }
        guard controller.busyPairingLine == nil else {
            return "This Mac shows no code while a device controls it."
        }
        guard offer?.isUsed != true else {
            return controller.pendingPairingApprovals.isEmpty
                ? "A device is pairing with this Mac."
                : "A device waits for your answer."
        }
        return switch offer?.mode {
        case .manualDetails:
            "Enter these details in Vetro on your iPhone or iPad."
        case .qrCode, nil:
            "Scan this code with Vetro on your iPhone or iPad."
        }
    }

    @ViewBuilder private var content: some View {
        if !controller.isHosting {
            VStack(spacing: 12) {
                if let message = controller.errorMessage(in: .hosting) {
                    KitErrorText(text: message)
                }
                if !controller.hasUnusableKey {
                    Text("Start sharing to show the pairing code.")
                        .foregroundStyle(palette.textSecondary.color)
                    Button(RemoteSetupAction.startHosting.title) {
                        Task { await controller.performRemoteSetupAction(.startHosting) }
                    }
                    .buttonStyle(.kit(.prominent))
                }
            }
        } else {
            VStack(spacing: 16) {
                if let pairingFailure {
                    KitErrorText(text: pairingFailure)
                }
                MissingPermissionCard(controller: controller)
                PairingApprovalCard(approvals: controller.pendingPairingApprovals, controller: controller)
                switch controller.shownDevices {
                case .loaded: offerContent
                case .unread: ProgressView()
                case .unreadable, .savedByANewerVersion, .keyMissing: KitErrorText(text: controller.emptyDevicesLine)
                }
            }
        }
    }

    @ViewBuilder private var busyLine: some View {
        if let line = controller.busyPairingLine {
            KitCard {
                KitRow(glyph: KitRowGlyph(systemImage: "iphone", tint: .orange), title: line)
            }
            .accessibilityIdentifier("host.busyPairing")
        }
    }

    @ViewBuilder private var offerContent: some View {
        if let offer, offer.isUsed {
            if controller.pendingPairingApprovals.isEmpty {
                ProgressView()
            }
        } else if let offer {
            switch offer.mode {
            case .qrCode:
                VStack(spacing: 16) {
                    qrCode(offer)
                    PairingTicketRing(ticket: offer.ticket)
                }
            case .manualDetails:
                manualDetails(offer)
            }
        } else if controller.hasPairedNewDevice {
            VStack(spacing: 16) {
                PairingPracticeField()
                busyLine
                Button("Pair Another Device") {
                    requestedMode = .qrCode
                    pairingFailure = nil
                    controller.pairAnotherDevice()
                }
                .buttonStyle(.kit())
            }
        } else if controller.busyPairingLine != nil {
            VStack(spacing: 16) {
                busyLine
                Button("End Session") {
                    Task { await controller.endSessionToPair() }
                }
                .buttonStyle(.kit(.prominent))
                .accessibilityIdentifier("host.endSessionToPair")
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
            Text(reachabilityLine(for: offer))
                .font(.callout)
                .foregroundStyle(palette.textSecondary.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reachabilityLine(for offer: ActivePairingOffer) -> String {
        let hasCloudflare = offer.advertisedRoutes.contains { route in
            switch route {
            case .cloudflareNamedTunnel, .cloudflareQuickTunnel: true
            case .localNetwork, .tailnet: false
            }
        }
        if hasCloudflare {
            return "Your iPhone or iPad can reach this Mac on the same network, or with Tailscale or Cloudflare."
        }
        return "Your iPhone or iPad must reach this Mac, on the same network or through Tailscale."
    }

    private func manualDetails(_ offer: ActivePairingOffer) -> some View {
        KitCard {
            ForEach(offer.manualCopyableEndpoints) { endpoint in
                copyRow(title: endpoint.title, value: endpoint.value)
            }
            copyRow(title: "Mac Key", value: offer.manualPublicKey)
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

    private var footer: some View {
        HStack {
            switch offer?.isUsed == true ? nil : offer?.mode {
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
                controller.dismissPairingOffer()
                dismiss()
            }
            .buttonStyle(.kit(.prominent))
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var offerRenewalKey: String {
        [
            "\(controller.isHosting)",
            "\(controller.pairingOfferRenewalCount)",
            controller.busyPairingLine == nil ? "free" : "busy",
            requestedMode.map(String.init(describing:)) ?? "initial",
            "\(renewalRequestNonce)",
            controller.activePairingOffer?.manualCodeCheck == .denied ? "denied" : "open",
            controller.cloudflareState.activeRoute?.canonicalString ?? "no-tunnel"
        ].joined(separator: "-")
    }

    private func showOffer(_ mode: PairingChannelMode) {
        requestedMode = mode
        renewalRequestNonce &+= 1
        pairingFailure = nil
    }

    private static func failureLine(for error: any Error) -> String {
        if case TransportError.noAvailableRoutes = error {
            return "This Mac has no network that a phone can reach. Connect it to Wi-Fi."
        }
        return "Vetro could not make a code. Close this window, then open Pair Device again."
    }
}

private struct PairingPracticeField: View {
    @State private var text = (["Click here, then type.", ""] + (3 ... 30).map { "Line \($0)" }).joined(separator: "\n")
    @FocusState private var isFocused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.title)
            .foregroundStyle(palette.textPrimary.color)
            .scrollContentBackground(.hidden)
            .padding(10)
            .frame(height: 190)
            .background(palette.card.color, in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
            .focused($isFocused)
            .accessibilityLabel("Practice Field")
            .accessibilityIdentifier("host.practiceField")
            .onAppear { isFocused = true }
    }
}
