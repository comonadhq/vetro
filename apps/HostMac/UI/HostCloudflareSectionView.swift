import AppKit
import SwiftUI

struct HostCloudflareSectionView: View {
    @Bindable var controller: HostSessionController
    @State private var showNamedTunnelSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            headerRow
            if let approval = controller.cloudflareState.pendingQuickTunnelApproval {
                quickTunnelApprovalCard(approval)
            }
            if let route = controller.cloudflareState.activeRoute {
                activeRouteRow(route.canonicalString)
            }
            quickTunnelToggleRow
            if showNamedTunnelSettings {
                namedTunnelSettingsForm
            }
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Cloudflare Tunnel")
                    .font(.caption.weight(.semibold))
                Text(controller.cloudflareState.statusSummary)
                    .font(.caption2.monospaced())
                    .foregroundStyle(controller.cloudflareState.activeRoute == nil ? Color.secondary : Color.green)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button(showNamedTunnelSettings ? "Hide" : "Configure") {
                showNamedTunnelSettings.toggle()
            }
            .controlSize(.mini)
        }
    }

    private func activeRouteRow(_ canonical: String) -> some View {
        HStack(spacing: 6) {
            Text(canonical)
                .font(.caption2.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(canonical, forType: .string)
            }
            .controlSize(.mini)
            Button("Stop") {
                Task { await controller.stopCloudflareTunnel() }
            }
            .controlSize(.mini)
        }
    }

    private var quickTunnelToggleRow: some View {
        Toggle(
            "Opt-In Quick Tunnel (Host Approval)",
            isOn: Binding(
                get: { controller.cloudflareState.isQuickTunnelEnabled },
                set: { enabled in
                    Task { _ = try? await controller.setQuickTunnelEnabled(enabled) }
                }
            )
        )
        .font(.caption2)
        .toggleStyle(.switch)
        .controlSize(.mini)
    }

    private func quickTunnelApprovalCard(_ prompt: PendingQuickTunnelApprovalPrompt) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Approve Quick Tunnel pairing for \(prompt.clientName)?")
                .font(.caption.weight(.semibold))
            Text("SAS: \(prompt.shortAuthenticationString)")
                .font(.caption2.monospaced())
            HStack(spacing: 8) {
                Button("Approve") { controller.approveQuickTunnelPairing() }
                    .controlSize(.small)
                Button("Deny", role: .destructive) { controller.denyQuickTunnelPairing() }
                    .controlSize(.small)
            }
        }
        .padding(8)
        .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
    }

    private var namedTunnelSettingsForm: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField("Hostname (mac.example.com)", text: $controller.cloudflareState.namedHostname)
                .textFieldStyle(.roundedBorder)
                .font(.caption2)
            SecureField("Cloudflare Tunnel Token", text: $controller.cloudflareState.tunnelTokenDraft)
                .textFieldStyle(.roundedBorder)
                .font(.caption2)
            TextField("Access Team Domain (optional)", text: $controller.cloudflareState.accessTeamDomain)
                .textFieldStyle(.roundedBorder)
                .font(.caption2)
            TextField("Access Audience AUD (optional)", text: $controller.cloudflareState.accessAudience)
                .textFieldStyle(.roundedBorder)
                .font(.caption2)
            TextField("Allowed Emails (comma-separated)", text: $controller.cloudflareState.accessAllowedEmails)
                .textFieldStyle(.roundedBorder)
                .font(.caption2)
            Button("Start Named Tunnel") {
                Task { _ = try? await controller.startCloudflareNamedTunnel() }
            }
            .controlSize(.small)
            .disabled(
                controller.cloudflareState.namedHostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || controller.cloudflareState.tunnelTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty
            )
        }
        .padding(8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}
