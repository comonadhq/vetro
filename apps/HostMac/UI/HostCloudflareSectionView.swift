import AppKit
import SwiftUI

struct HostCloudflareSectionView: View {
    @Bindable var controller: HostSessionController
    @State private var showNamedTunnelSettings = false

    var body: some View {
        KitSectionHeader(title: "Cloudflare")
        KitCard {
            if let approval = controller.cloudflareState.pendingQuickTunnelApproval {
                quickTunnelApprovalRow(approval)
            }
            statusRow
            if controller.isHosting {
                if let route = controller.cloudflareState.activeRoute {
                    activeRouteRow(route.canonicalString)
                }
                quickTunnelToggleRow
                if showNamedTunnelSettings {
                    namedTunnelSettingsForm
                }
            }
        }
        if !controller.isHosting {
            KitFooter(text: "Start hosting to use a tunnel.")
        }
    }

    private var statusRow: some View {
        KitRow(
            glyph: KitRowGlyph(
                systemImage: "cloud",
                tint: controller.cloudflareState.activeRoute == nil ? .gray : .green
            ),
            title: "Cloudflare Tunnel",
            subtitle: controller.cloudflareState.statusSummary,
            isSubtitleMonospaced: true
        ) {
            if controller.isHosting {
                Button(showNamedTunnelSettings ? "Hide" : "Configure") {
                    showNamedTunnelSettings.toggle()
                }
                .buttonStyle(.kit())
            }
        }
    }

    private func activeRouteRow(_ canonical: String) -> some View {
        KitRow(title: "Tunnel address", subtitle: canonical, isSubtitleMonospaced: true) {
            HStack(spacing: 8) {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(canonical, forType: .string)
                }
                .buttonStyle(.kit())
                Button("Stop") {
                    Task { await controller.stopCloudflareTunnel() }
                }
                .buttonStyle(.kit(.destructive))
            }
        }
    }

    private var quickTunnelToggleRow: some View {
        KitRow(title: "Quick Tunnel", subtitle: "Opt-in. The Host approves each pairing.") {
            Toggle(
                "Quick Tunnel",
                isOn: Binding(
                    get: { controller.cloudflareState.isQuickTunnelEnabled },
                    set: { enabled in
                        Task { _ = try? await controller.setQuickTunnelEnabled(enabled) }
                    }
                )
            )
            .toggleStyle(.switch)
            .labelsHidden()
        }
    }

    private func quickTunnelApprovalRow(_ prompt: PendingQuickTunnelApprovalPrompt) -> some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "exclamationmark.shield", tint: .orange),
            title: "Approve Quick Tunnel pairing for \(prompt.clientName)?",
            subtitle: "SAS: \(prompt.shortAuthenticationString)",
            isSubtitleMonospaced: true
        ) {
            HStack(spacing: 8) {
                Button("Approve") { controller.approveQuickTunnelPairing() }
                    .buttonStyle(.kit(.prominent))
                Button("Deny", role: .destructive) { controller.denyQuickTunnelPairing() }
                    .buttonStyle(.kit(.destructive))
            }
        }
    }

    private var namedTunnelSettingsForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Hostname (mac.example.com)", text: $controller.cloudflareState.namedHostname)
            SecureField("Cloudflare Tunnel Token", text: $controller.cloudflareState.tunnelTokenDraft)
            TextField("Access Team Domain (optional)", text: $controller.cloudflareState.accessTeamDomain)
            TextField("Access Audience AUD (optional)", text: $controller.cloudflareState.accessAudience)
            TextField("Allowed Emails (comma-separated)", text: $controller.cloudflareState.accessAllowedEmails)
            HStack {
                Spacer()
                Button("Start Named Tunnel") {
                    Task { _ = try? await controller.startCloudflareNamedTunnel() }
                }
                .buttonStyle(.kit(.prominent))
                .disabled(
                    controller.cloudflareState.namedHostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || controller.cloudflareState.tunnelTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        .isEmpty
                )
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }
}
