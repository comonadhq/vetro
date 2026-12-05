import AppKit
import NetworkAdapters
import SwiftUI
import TransportCore

struct RemoteSetupView: View {
    static let windowID = "remote-setup"

    @Bindable var controller: HostSessionController

    var body: some View {
        ScrollView {
            RemoteSetupContent(controller: controller)
        }
        .frame(width: 580)
        .frame(minHeight: 480, idealHeight: 820)
        .onAppear {
            NSApplication.shared.activate()
        }
        .task {
            await controller.remoteSetupDidOpen()
        }
        .onDisappear {
            controller.remoteSetupDidClose()
        }
    }
}

struct RemoteSetupContent: View {
    @Bindable var controller: HostSessionController

    private var nodeState: TailnetNodeState {
        controller.remoteSetup.nodeState
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            methodCard
            statusCard
            if let node = nodeState.runningNode {
                addressCard(node)
                pairingCard(node)
                accessCard(node)
                if let status = controller.remoteSetup.status {
                    connectionCard(status)
                }
            }
            pairedDevicesCard
            Text("Vetro is not made by Tailscale.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .padding(24)
    }

    private var methodCard: some View {
        RemoteSetupCard(header: "Method") {
            RemoteSetupRowView(
                systemImage: "point.3.connected.trianglepath.dotted",
                glyphStyle: .accentColor,
                title: "Tailscale",
                subtitle: "Private, no domain needed"
            ) {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
            }
            Divider()
            RemoteSetupRowView(
                systemImage: "cloud",
                title: "Cloudflare Tunnel",
                subtitle: "Uses your own domain"
            ) {
                Button("Later") {}
                    .disabled(true)
            }
            .opacity(0.6)
        }
    }

    private var statusCard: some View {
        let step = controller.isTailnetAvailable
            ? controller.remoteSetupStep
            : RemoteSetupStep(line: "Remote access is not available on this Mac.", action: nil, showsProgress: false)
        let glyph = statusGlyph
        return RemoteSetupCard(header: "Your Tailnet") {
            RemoteSetupRowView(
                systemImage: glyph.name,
                glyphStyle: glyph.color,
                title: "Tailscale",
                subtitle: step.line
            ) {
                HStack(spacing: 10) {
                    if step.showsProgress {
                        ProgressView()
                            .controlSize(.small)
                    }
                    if let action = step.action {
                        Button(action.title) {
                            Task { await controller.performRemoteSetupAction(action) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(action == .cancel ? .gray : .accentColor)
                    }
                }
            }
        }
    }

    private var statusGlyph: (name: String, color: Color) {
        switch nodeState {
        case .running:
            ("checkmark.circle.fill", .green)
        case .starting, .awaitingLogin:
            ("arrow.triangle.2.circlepath", .accentColor)
        case .awaitingApproval:
            ("hourglass", .orange)
        case .failed:
            ("exclamationmark.triangle.fill", .orange)
        case .stopped, .signedOut:
            ("person.crop.circle", .secondary)
        }
    }

    private func addressCard(_ node: TailnetSelf) -> some View {
        let address = magicDNSName(of: node)
        return RemoteSetupCard(footer: controller.remoteSetupNodeNameLine) {
            RemoteSetupRowView(
                systemImage: "globe",
                title: "Remote Address",
                subtitle: address,
                isSubtitleMonospaced: true
            ) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(address, forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
        }
    }

    private func pairingCard(_ node: TailnetSelf) -> some View {
        RemoteSetupCard(header: "Pair a Device") {
            VStack(spacing: 12) {
                if !controller.isHosting {
                    Text("Start hosting to show the pairing code.")
                        .foregroundStyle(.secondary)
                    Button("Start Hosting") {
                        Task { try? await controller.startHosting() }
                    }
                    .buttonStyle(.borderedProminent)
                } else if let offer = controller.activePairingOffer, offer.mode == .qrCode {
                    PairingCodeTile(qrURI: offer.qrURI)
                    VStack(spacing: 2) {
                        Label(node.nodeName.rawValue, systemImage: "laptopcomputer")
                            .font(.headline)
                        Text(node.account.tailnetName)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Text("Scan this code with Vetro on your iPhone or iPad.")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                    PairingTicketRing(expiresAtUnixSeconds: offer.ticket.expiresAtUnixSeconds)
                } else if controller.activePairingOffer?.mode == .manualDetails {
                    Text("Manual pairing is open in the menu bar.")
                        .foregroundStyle(.secondary)
                    Button("Show QR Code") {
                        Task { _ = try? await controller.beginPairing(mode: .qrCode) }
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
        .task(id: offerRenewalKey) {
            await controller.keepRemoteSetupOfferFresh()
        }
    }

    private var offerRenewalKey: String {
        "\(controller.isHosting)-\(controller.activePairingOffer?.ticket.offerID.uuidString ?? "none")"
    }

    private func accessCard(_ node: TailnetSelf) -> some View {
        RemoteSetupCard(header: "Access") {
            RemoteSetupRowView(
                systemImage: "person.badge.shield.checkmark",
                title: "Your account",
                subtitle: "Devices signed in as \(node.account.loginName) can connect."
            ) {
                EmptyView()
            }
            Divider()
            RemoteSetupRowView(
                systemImage: "person.2",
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
                Divider()
                otherPeersPolicyEditor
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
                    .disabled(!controller.canApplyTailscalePeerPolicyDraft)
                }
            }
        }
    }

    private func connectionCard(_ status: TailnetNodeStatus) -> some View {
        let rows = remoteSetupConnectionRows(from: status)
        return RemoteSetupCard(header: "Connection") {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 {
                    Divider()
                }
                HStack {
                    Text(row.title)
                    Spacer(minLength: 12)
                    Text(row.value)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 10)
            }
        }
    }

    private var pairedDevicesCard: some View {
        let rows = controller.remoteSetupPairedClients
        return RemoteSetupCard(
            header: "Paired Devices",
            footer: "Direct is the fastest path. Peer relay sends traffic through another of your devices. "
                + "Relay sends traffic through a Tailscale server. Idle means no recent traffic. "
                + "Offline means the device is not on your tailnet now."
        ) {
            if let join = controller.remoteSetup.lastJoin {
                Label(join.line, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .padding(.vertical, 10)
                Divider()
            }
            if rows.isEmpty {
                Text("No paired devices yet.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider()
                }
                RemoteSetupRowView(
                    systemImage: "iphone",
                    title: row.deviceName,
                    subtitle: row.nodeName ?? "No tailnet name yet",
                    isSubtitleMonospaced: row.nodeName != nil
                ) {
                    if let pathWord = row.pathWord {
                        Text(pathWord)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func magicDNSName(of node: TailnetSelf) -> String {
        if case let .tailnet(route) = controller.tailscaleRoute {
            return route.magicDNSName
        }
        return "\(node.nodeName.rawValue).\(node.account.magicDNSSuffix)"
    }
}
