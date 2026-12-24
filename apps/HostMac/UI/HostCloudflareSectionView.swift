import AppKit
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct HostCloudflareSectionView: View {
    @Bindable var controller: HostSessionController
    @State private var showManualSetup = false
    @State private var showAccessPolicyEditor = false

    var body: some View {
        let confirmation = controller.cloudflareState.signOutConfirmation
        KitSectionHeader(title: "Cloudflare")
        KitCard {
            if let prompt = controller.cloudflareState.pendingQuickTunnelApproval {
                PairingApprovalRow(approval: .quickTunnel(prompt), controller: controller)
            }
            statusRow(confirmation: confirmation)
            if let confirmation {
                signOutConfirmationRow(confirmation)
            }
            if let message = controller.errorMessage(in: .tunnel) {
                KitErrorText(text: message)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 10)
            }
            if controller.isHosting {
                if let route = controller.cloudflareState.activeRoute {
                    activeRouteRow(route.canonicalString)
                }
                accessGuidanceRows
            }
            quickTunnelToggleRow
            if controller.isHosting, showManualSetup {
                manualTunnelForm
            }
        }
        footerView
    }

    @ViewBuilder private var footerView: some View {
        if !controller.isHosting {
            if controller.isCloudflareSignInAvailable, controller.canSetUpRemoteAccess {
                KitFooter(
                    text: "\(HostFunction.cloudflareTunnel.sentence) Vetro keeps no Cloudflare password."
                )
            } else {
                KitFooter(text: "Start sharing to use a tunnel.")
            }
        }
    }

    private func statusRow(confirmation: CloudflareSignOutConfirmation?) -> some View {
        let step = controller.cloudflareSetupStep
        let savedSummary = controller.cloudflareState.savedLocalTunnelSummary
        let showsSavedStopped = controller.cloudflareState.signInState == .signedOut
            && controller.cloudflareState.activeRoute == nil
            && savedSummary != nil
        let showsSignInSubtitle = controller.cloudflareState.signInState != .signedOut
            || (controller.isCloudflareSignInAvailable && controller.cloudflareState.activeRoute == nil)
        let subtitle: String = if showsSavedStopped, let savedSummary {
            "Stopped · \(savedSummary.hostname)"
        } else if showsSignInSubtitle {
            step.line
        } else {
            controller.cloudflareState.statusSummary
        }
        let canShowManualConfigure = controller.isHosting && !step.showsProgress
            && !isSignedInRunning
        return KitRow(
            glyph: statusGlyph,
            title: HostFunction.cloudflareTunnel.title,
            subtitle: subtitle,
            isSubtitleMonospaced: !showsSignInSubtitle && !showsSavedStopped
        ) {
            HStack(spacing: 8) {
                if step.showsProgress {
                    ProgressView()
                        .controlSize(.small)
                }
                if confirmation == nil {
                    signInControls
                }
                if canShowManualConfigure {
                    Button(showManualSetup ? "Hide" : "Configure") {
                        showManualSetup.toggle()
                    }
                    .buttonStyle(.kit())
                }
            }
        }
        .home(.cloudflareTunnel)
    }

    private var isSignedInRunning: Bool {
        if case .running = controller.cloudflareState.signInState {
            return true
        }
        return false
    }

    @ViewBuilder private var signInControls: some View {
        switch controller.cloudflareState.signInState {
        case .signedOut, .failed:
            if controller.cloudflareState.activeRoute == nil {
                if controller.hasSavedLocalCloudflareTunnel {
                    let isFailed = if case .failed = controller.cloudflareState.signInState {
                        true
                    } else {
                        false
                    }
                    Button(isFailed ? "Retry" : "Start Tunnel") {
                        Task { await controller.startSavedCloudflareTunnel() }
                    }
                    .buttonStyle(.kit(.prominent))
                    .disabled(!controller.canSetUpRemoteAccess)
                    Button("Sign Out") {
                        Task { await controller.requestCloudflareSignOut() }
                    }
                    .buttonStyle(.kit())
                } else if controller.isCloudflareSignInAvailable {
                    Button(controller.cloudflareSetupStep.primaryAction?.title ?? "Sign in to Cloudflare") {
                        Task { await controller.signInToCloudflare() }
                    }
                    .buttonStyle(.kit(.prominent))
                    .disabled(!controller.canSetUpRemoteAccess)
                }
            }
        case let .awaitingBrowserSignIn(signInURL):
            if signInURL != nil {
                Button("Open Browser") {
                    controller.openCloudflareSignInURL()
                }
                .buttonStyle(.kit())
            }
            Button("Cancel") {
                controller.cancelCloudflareSignIn()
            }
            .buttonStyle(.kit())
        case .provisioningTunnel:
            Button("Cancel") {
                controller.cancelCloudflareSignIn()
            }
            .buttonStyle(.kit())
        case .running:
            Button("Sign Out") {
                Task { await controller.requestCloudflareSignOut() }
            }
            .buttonStyle(.kit())
        }
    }

    private func activeRouteRow(_ canonical: String) -> some View {
        KitRow(title: "Tunnel Address", subtitle: canonical, isSubtitleMonospaced: true) {
            HStack(spacing: 8) {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(canonical, forType: .string)
                }
                .buttonStyle(.kit())
                Button("Stop") {
                    Task { await controller.turnTunnelOff() }
                }
                .buttonStyle(.kit(.destructive))
            }
        }
    }

    @ViewBuilder private var accessGuidanceRows: some View {
        if case let .running(summary) = controller.cloudflareState.signInState {
            if !summary.accessConfigured {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "shield.lefthalf.filled", tint: .orange),
                    title: "Protect With Cloudflare Access",
                    subtitle: "Create an Access app for \(summary.hostname) in Cloudflare. Then paste its values here."
                ) {
                    Button("Open Dashboard") {
                        controller.openCloudflareAccessDashboard()
                    }
                    .buttonStyle(.kit())
                }
                accessPolicyForm
            } else {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .green),
                    title: "Cloudflare Access",
                    subtitle: "Protected · \(controller.cloudflareState.accessTeamDomain)"
                ) {
                    Button(showAccessPolicyEditor ? "Hide" : "Edit") {
                        showAccessPolicyEditor.toggle()
                    }
                    .buttonStyle(.kit())
                }
                if showAccessPolicyEditor {
                    accessPolicyForm
                }
            }
        }
    }

    private var accessPolicyForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(
                "Team Domain (team.cloudflareaccess.com)",
                text: $controller.cloudflareState.accessTeamDomain
            )
            TextField("Application Audience (AUD) Tag", text: $controller.cloudflareState.accessAudience)
            TextField(
                "Allowed Emails (optional), with commas between them",
                text: $controller.cloudflareState.accessAllowedEmails
            )
            HStack {
                Spacer()
                Button("Save Protection") {
                    Task {
                        do {
                            try await controller.applyCloudflareAccessPolicy()
                            showAccessPolicyEditor = false
                        } catch {}
                    }
                }
                .buttonStyle(.kit(.prominent))
                .disabled(
                    controller.cloudflareState.accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || controller.cloudflareState.accessAudience
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
    }
}

private extension HostCloudflareSectionView {
    func signOutConfirmationRow(_ confirmation: CloudflareSignOutConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign out of Cloudflare?")
                    .font(.body.weight(.medium))
                    .foregroundStyle(palette.textPrimary.color)
                Text(confirmation.message)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    controller.cancelCloudflareSignOut()
                }
                .buttonStyle(.kit())
                .keyboardShortcut(.cancelAction)
                Button("Sign Out", role: .destructive) {
                    Task { await controller.confirmCloudflareSignOut() }
                }
                .buttonStyle(.kit(.destructive))
            }
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }

    var quickTunnelToggleRow: some View {
        KitRow(
            title: HostFunction.quickTunnel.title,
            subtitle: controller.canSetUpRemoteAccess ? HostFunction.quickTunnel.sentence : "Start sharing first."
        ) {
            Toggle(
                HostFunction.quickTunnel.title,
                isOn: Binding(
                    get: { controller.cloudflareState.isQuickTunnelEnabled },
                    set: { enabled in
                        Task { _ = try? await controller.setQuickTunnelEnabled(enabled) }
                    }
                )
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(!controller.isHosting)
        }
        .home(.quickTunnel)
    }

    var manualTunnelForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Address (mac.example.com)", text: $controller.cloudflareState.namedHostname)
            SecureField("Tunnel Token", text: $controller.cloudflareState.tunnelTokenDraft)
            TextField("Team Domain (optional)", text: $controller.cloudflareState.accessTeamDomain)
            TextField("Application Audience (AUD) Tag (optional)", text: $controller.cloudflareState.accessAudience)
            TextField(
                "Allowed Emails (optional), with commas between them",
                text: $controller.cloudflareState.accessAllowedEmails
            )
            HStack {
                Spacer()
                Button("Start Tunnel") {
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

    var statusGlyph: KitRowGlyph {
        switch controller.cloudflareState.signInState {
        case .running:
            KitRowGlyph(systemImage: "cloud.fill", tint: .green)
        case .awaitingBrowserSignIn, .provisioningTunnel:
            KitRowGlyph(systemImage: "arrow.triangle.2.circlepath", tint: .blue)
        case .failed:
            KitRowGlyph(systemImage: "exclamationmark.triangle", tint: .orange)
        case .signedOut:
            KitRowGlyph(
                systemImage: "cloud",
                tint: controller.cloudflareState.activeRoute == nil ? .gray : .green
            )
        }
    }
}
