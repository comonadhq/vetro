import AppKit
import NetworkAdapters
import SwiftUI

struct HostMenuBarView: View {
    @Bindable var controller: HostSessionController
    @Bindable var lifecycleStore: HostAppLifecycleStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if let banner = controller.accessibilityBannerMessage {
                accessibilityBanner(banner)
            }
            if let captureBanner = controller.screenRecordingBannerMessage {
                screenRecordingBanner(captureBanner)
            }
            if let errorMessage = controller.lastErrorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            controlsSection
            if controller.isHosting {
                remoteRoutesSection
                Divider()
                HostCloudflareSectionView(controller: controller)
                Divider()
                pairingSection
            }
            pairedPeersSection
            Divider()
            HostAppSettingsSectionView(lifecycleStore: lifecycleStore)
            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 320)
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Vetro Host")
                    .font(.headline)
                Text(statusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if controller.isSharingBadgeVisible {
                Label(controller.isViewOnly ? "View-Only" : "Sharing", systemImage: "record.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(controller.isViewOnly ? .orange : .red)
            }
        }
    }

    private var remoteRoutesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tailscale Route")
                        .font(.caption.weight(.semibold))
                    Text(controller.tailscaleStatusSummary)
                        .font(.caption2.monospaced())
                        .foregroundStyle(controller.tailscaleRoute == nil ? Color.secondary : Color.green)
                }
                Spacer()
                Button("Refresh") {
                    Task { await controller.refreshTailscaleRoute() }
                }
                .controlSize(.mini)
            }
            Picker(
                "Peer Policy",
                selection: Binding(
                    get: { controller.tailscalePolicyMode },
                    set: { nextMode in
                        Task { await controller.selectTailscalePolicyMode(nextMode) }
                    }
                )
            ) {
                ForEach(TailscalePeerPolicyMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .font(.caption)
            .controlSize(.mini)
            if controller.tailscalePolicyMode != .anyPeer {
                HStack(spacing: 6) {
                    TextField(
                        controller.tailscalePolicyMode == .allowedLogins
                            ? "user@example.com, ..."
                            : "tag:personal, ...",
                        text: $controller.tailscalePolicyFilterText
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.caption2)
                    Button("Apply") {
                        Task {
                            await controller.applyTailscalePeerPolicyDraft(
                                mode: controller.tailscalePolicyMode,
                                filterText: controller.tailscalePolicyFilterText
                            )
                        }
                    }
                    .controlSize(.mini)
                    .disabled(!controller.canApplyTailscalePeerPolicyDraft)
                }
            }
        }
    }

    private func accessibilityBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            HStack(spacing: 8) {
                Button("Open Settings") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                Button("Recheck") {
                    Task { await controller.recheckPermissions() }
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func screenRecordingBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "video.slash.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Open Settings") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                Button("Recheck") {
                    Task { await controller.recheckPermissions() }
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(controller.isHosting ? "Stop Hosting" : "Start Hosting") {
                    Task {
                        if controller.isHosting {
                            await controller.stopHosting()
                        } else {
                            try? await controller.startHosting()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(controller.isHosting ? .red : .accentColor)
                Spacer()
                Toggle(
                    "View-Only",
                    isOn: Binding(
                        get: { controller.isViewOnly },
                        set: { next in Task { await controller.setViewOnly(next) } }
                    )
                )
                .disabled(controller.isForcedViewOnly)
            }
            if let sas = controller.activeShortAuthenticationString {
                Text("Session SAS: \(sas)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            if let surfaceSummary = controller.surfaceStatusSummary {
                Text("Surface: \(surfaceSummary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var pairingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pair New Client")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                Button("QR Code") {
                    Task { _ = try? await controller.beginPairing(mode: .qrCode) }
                }
                Button("Manual Details") {
                    Task { _ = try? await controller.beginPairing(mode: .manualDetails) }
                }
            }
            .controlSize(.small)
            if let offer = controller.activePairingOffer {
                pairingOfferCard(offer)
            }
        }
    }

    private func pairingOfferCard(_ offer: ActivePairingOffer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if offer.mode == .qrCode, let cgImage = QRCodeRenderer.renderCGImage(from: offer.qrURI) {
                Image(decorative: cgImage, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 148, height: 148)
            }
            ForEach(offer.manualCopyableEndpoints) { endpoint in
                copyableField(title: endpoint.title, value: endpoint.value)
            }
            copyableField(title: "Public Key", value: offer.manualPublicKey)
            if offer.mode == .manualDetails {
                copyableField(title: "One-time PSK", value: offer.manualPreSharedKey)
            }
            if let pendingSAS = offer.pendingManualSAS {
                HStack(spacing: 8) {
                    Text("Match SAS \(pendingSAS)?")
                        .font(.caption.monospaced().weight(.semibold))
                    Button("Approve") { controller.approveManualSAS() }
                        .controlSize(.small)
                    Button("Deny") { controller.denyManualSAS() }
                        .controlSize(.small)
                }
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func copyableField(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                }
                .controlSize(.mini)
            }
            Text(value)
                .font(.caption2.monospaced())
                .textSelection(.enabled)
        }
    }

    private var pairedPeersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Paired Clients (\(controller.pairedPeers.count))")
                .font(.subheadline.weight(.semibold))
            if controller.pairedPeers.isEmpty {
                Text("No paired devices yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(controller.pairedPeers, id: \.publicKeyHex) { peer in
                    HStack {
                        Text(peer.name)
                            .font(.caption)
                        Spacer()
                        Button("Revoke", role: .destructive) {
                            Task { try? await controller.revokePeer(peer) }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Text("\(HostRuntimeInfo.statusSummary) · \(lifecycleStore.versionDisplayString)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Quit") {
                Task {
                    await controller.shutdownForTermination()
                    NSApplication.shared.terminate(nil)
                }
            }
            .controlSize(.small)
        }
    }
}

private extension HostMenuBarView {
    var statusLine: String {
        if let peerName = controller.activePeerName {
            let routeTag = switch controller.activeTransportKind {
            case .localNetwork:
                "LAN"
            case .tailscaleDirect:
                "Tailscale"
            case .cloudflareNamedTunnel:
                "Cloudflare"
            case .cloudflareQuickTunnel:
                "Quick Tunnel"
            }
            return "Connected (\(routeTag)): \(peerName)"
        }
        if controller.isHosting, let port = controller.listeningPort {
            var activeLanes = ["LAN"]
            if controller.tailscaleRoute != nil {
                activeLanes.append("Tailscale")
            }
            if let cfRoute = controller.cloudflareState.activeRoute {
                if case .cloudflareQuickTunnel = cfRoute {
                    activeLanes.append("Quick Tunnel")
                } else {
                    activeLanes.append("Cloudflare")
                }
            }
            return "Listening on \(activeLanes.joined(separator: " + ")) port \(port)"
        }
        return HostRuntimeInfo.statusSummary
    }
}
