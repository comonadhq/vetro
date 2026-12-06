import AppKit
import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct RemoteAccessPane: View {
    @Bindable var controller: HostSessionController
    @State private var isPairing = false

    var body: some View {
        KitPage {
            HostingCard(controller: controller)
            if let node = controller.remoteSetup.nodeState.runningNode {
                remoteAddressCard(node)
            }
            TailnetGroup(controller: controller)
            if let node = controller.remoteSetup.nodeState.runningNode {
                AccessGroup(controller: controller, loginName: node.account.loginName)
                if let status = controller.remoteSetup.runningStatus {
                    ConnectionGroup(rows: remoteSetupConnectionRows(from: status))
                }
            }
            PairedDevicesGroup(controller: controller)
            HostCloudflareSectionView(controller: controller)
            Text("Vetro is not made by Tailscale.")
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
                .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $isPairing) {
            PairingSheet(controller: controller)
        }
        .onAppear {
            NSApplication.shared.activate()
        }
        .task {
            await controller.remoteSetupDidOpen()
        }
        .onDisappear {
            Task { await controller.remoteSetupDidClose() }
        }
    }

    @ViewBuilder
    private func remoteAddressCard(_ node: TailnetSelf) -> some View {
        let address = remoteAddress(of: node)
        KitCard {
            KitRow(title: "Remote Address", subtitle: address, isSubtitleMonospaced: true) {
                HStack(spacing: 8) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(address, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.kit())
                    .help("Copy")
                    pairButton
                }
            }
        }
        if let line = controller.remoteSetupNodeNameLine {
            KitFooter(text: line)
        }
    }

    private var pairButton: some View {
        Button {
            isPairing = true
        } label: {
            Label("Pair", systemImage: "qrcode")
        }
        .buttonStyle(.kit(.prominent))
    }

    private func remoteAddress(of node: TailnetSelf) -> String {
        if case let .tailnet(route) = controller.tailscaleRoute {
            return route.magicDNSName
        }
        return "\(node.nodeName.rawValue).\(node.account.magicDNSSuffix)"
    }
}

private struct HostingCard: View {
    let controller: HostSessionController

    var body: some View {
        KitCard {
            HStack(spacing: 12) {
                KitGlyphTile(
                    systemImage: "desktopcomputer",
                    tint: controller.isHosting ? .green : .gray,
                    size: 36
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(controller.hostDisplayName)
                        .font(.headline)
                        .foregroundStyle(palette.textPrimary.color)
                    Text(controller.hostingStatusLine)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if controller.isHosting {
                    Button("Stop Hosting", role: .destructive) {
                        Task { await controller.stopHosting() }
                    }
                    .buttonStyle(.kit(.destructive))
                } else {
                    Button(RemoteSetupAction.startHosting.title) {
                        Task { await controller.performRemoteSetupAction(.startHosting) }
                    }
                    .buttonStyle(.kit(.prominent))
                }
            }
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 12)
        }
    }
}

private struct AccessGroup: View {
    @Bindable var controller: HostSessionController
    let loginName: String

    var body: some View {
        KitSectionHeader(title: "Access")
        KitCard {
            KitRow(title: "Your account", subtitle: "Devices signed in as \(loginName) can connect.")
            KitRow(
                title: "Allow other people and tagged devices",
                subtitle: "Leave this off to allow only your account."
            ) {
                Toggle(
                    "Allow other people and tagged devices",
                    isOn: Binding(
                        get: { controller.allowsOtherTailnetPeers },
                        set: { allows in Task { await controller.setAllowsOtherTailnetPeers(allows) } }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
            }
            if controller.allowsOtherTailnetPeers {
                otherPeersPolicyEditor
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 10)
            }
        }
    }

    private var otherPeersPolicyEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(
                "Who else",
                selection: Binding(
                    get: { controller.tailscalePolicyMode },
                    set: { nextMode in Task { await controller.selectTailscalePolicyMode(nextMode) } }
                )
            ) {
                ForEach(TailscalePeerPolicyMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            if controller.tailscalePolicyMode != .anyPeer {
                HStack(spacing: 8) {
                    TextField(
                        controller.tailscalePolicyMode == .allowedLogins
                            ? "user@example.com, ..."
                            : "tag:personal, ...",
                        text: $controller.tailscalePolicyFilterText
                    )
                    .textFieldStyle(.roundedBorder)
                    Button("Apply") {
                        Task {
                            await controller.applyTailscalePeerPolicyDraft(
                                mode: controller.tailscalePolicyMode,
                                filterText: controller.tailscalePolicyFilterText
                            )
                        }
                    }
                    .buttonStyle(.kit())
                    .disabled(!controller.canApplyTailscalePeerPolicyDraft)
                }
            }
        }
    }
}

private struct ConnectionGroup: View {
    let rows: [RemoteSetupRow]

    var body: some View {
        KitSectionHeader(title: "Connection")
        KitCard {
            ForEach(rows, id: \.title) { row in
                KitValueRow(title: row.title, value: row.value)
            }
        }
    }
}

private struct PairedDevicesGroup: View {
    let controller: HostSessionController

    var body: some View {
        let rows = controller.remoteSetupPairedClients
        KitSectionHeader(title: "Paired Devices")
        KitCard {
            if let join = controller.remoteSetup.lastJoin {
                KitRow(glyph: KitRowGlyph(systemImage: "checkmark", tint: .green), title: join.line)
            }
            if rows.isEmpty {
                Text("No paired devices yet.")
                    .foregroundStyle(palette.textSecondary.color)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(rows) { row in
                KitRow(
                    glyph: KitRowGlyph(systemImage: "iphone", tint: .indigo),
                    title: row.deviceName,
                    subtitle: row.nodeName ?? "No tailnet name yet",
                    isSubtitleMonospaced: row.nodeName != nil
                ) {
                    if let pathWord = row.pathWord {
                        Text(pathWord)
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
            }
        }
        KitFooter(
            text: "Direct is the fastest path. Peer relay sends traffic through another of your devices. "
                + "Relay sends traffic through a Tailscale server. Idle means no recent traffic. "
                + "Offline means the device is not on your tailnet now."
        )
    }
}

private struct PairingSheet: View {
    let controller: HostSessionController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            pairingCode
                .frame(maxWidth: .infinity)
            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.kit(.prominent))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .background(palette.card.color)
        .task(id: offerRenewalKey) {
            await controller.keepRemoteSetupOfferFresh()
        }
    }

    private var pairingCode: some View {
        VStack(spacing: 12) {
            if let node = controller.remoteSetup.nodeState.runningNode {
                if !controller.isHosting {
                    Text("Start hosting to show the pairing code.")
                        .foregroundStyle(palette.textSecondary.color)
                    Button(RemoteSetupAction.startHosting.title) {
                        Task { await controller.performRemoteSetupAction(.startHosting) }
                    }
                    .buttonStyle(.kit(.prominent))
                } else if let offer = controller.activePairingOffer, offer.mode == .qrCode {
                    PairingCodeTile(qrURI: offer.qrURI)
                    VStack(spacing: 2) {
                        Label(node.nodeName.rawValue, systemImage: "laptopcomputer")
                            .font(.headline)
                            .foregroundStyle(palette.textPrimary.color)
                        Text(node.account.tailnetName)
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                    }
                    Text("Scan this code with Vetro on your iPhone or iPad.")
                        .foregroundStyle(palette.textPrimary.color)
                        .multilineTextAlignment(.center)
                    PairingTicketRing(expiresAtUnixSeconds: offer.ticket.expiresAtUnixSeconds)
                } else if controller.activePairingOffer?.mode == .manualDetails {
                    Text("Manual pairing is open in the menu bar.")
                        .foregroundStyle(palette.textSecondary.color)
                    Button("Show QR Code") {
                        Task { _ = try? await controller.beginPairing(mode: .qrCode) }
                    }
                    .buttonStyle(.kit(.prominent))
                } else {
                    ProgressView()
                }
            } else {
                Text(controller.remoteSetupStep.line)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
    }

    private var offerRenewalKey: String {
        "\(controller.isHosting)-\(controller.activePairingOffer?.ticket.offerID.uuidString ?? "none")"
    }
}
