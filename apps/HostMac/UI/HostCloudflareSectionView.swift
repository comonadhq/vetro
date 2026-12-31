import AppKit
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct HostCloudflareSectionView: View {
    let controller: HostSessionController
    var openSetup: (CloudflareSetupPage) -> Void = { _ in }

    var body: some View {
        let confirmation = controller.cloudflareState.signOutConfirmation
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
        } else if isTokenTunnelStopped {
            ["Stopped", controller.cloudflareState.namedHostname].filter { !$0.isEmpty }.joined(separator: " · ")
        } else if isNotSetUp {
            "Your phone reaches this Mac from anywhere, on your own web address."
        } else if showsSignInSubtitle {
            step.line
        } else {
            controller.cloudflareState.statusSummary
        }
        return KitRow(
            glyph: statusGlyph,
            title: "Cloudflare",
            subtitle: subtitle,
            isSubtitleMonospaced: !showsSignInSubtitle && !showsSavedStopped && !isTokenTunnelStopped && !isNotSetUp
        ) {
            HStack(spacing: 8) {
                if step.showsProgress {
                    ProgressView()
                        .controlSize(.small)
                }
                if confirmation == nil {
                    signInControls
                }
                if !step.showsProgress, !isSignedInRunning {
                    Button("Set Up…") { openSetup(.choose) }
                        .buttonStyle(.kit())
                        .disabled(!controller.canSetUpRemoteAccess)
                }
            }
        }
        .home(.cloudflareTunnel)
    }

    private var isNotSetUp: Bool {
        controller.cloudflareState.signInState == .signedOut && controller.cloudflareState.activeRoute == nil
            && !controller.hasSavedLocalCloudflareTunnel && !controller.cloudflareState.ownsNamedTunnel
    }

    private var isTokenTunnelStopped: Bool {
        controller.cloudflareState.signInState == .signedOut && controller.cloudflareState.activeRoute == nil
            && controller.cloudflareState.ownsNamedTunnel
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
                    .buttonStyle(.kit())
                    .disabled(!controller.canSetUpRemoteAccess)
                }
            }
            if controller.cloudflareState.canSignOut {
                signOutButton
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
            signOutButton
        }
    }

    private var signOutButton: some View {
        Button("Sign Out") {
            Task { await controller.requestCloudflareSignOut() }
        }
        .buttonStyle(.kit())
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
        if controller.cloudflareState.hasUnprotectedTunnel {
            KitRow(
                glyph: KitRowGlyph(systemImage: "shield.lefthalf.filled", tint: .caution),
                title: "Protect With Cloudflare Access",
                subtitle: "Each person who knows the address can reach the door of this Mac. Only your paired phones "
                    + "can open it."
            ) {
                Button("Protect…") { openSetup(.protect) }
                    .buttonStyle(.kit())
            }
        } else if case .cloudflareNamedTunnel = controller.cloudflareState.activeRoute {
            KitRow(
                glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .green),
                title: "Cloudflare Access",
                subtitle: "Protected · \(controller.cloudflareState.accessTeamDomain)"
            ) {
                Button("Edit…") { openSetup(.protect) }
                    .buttonStyle(.kit())
            }
        }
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

    var statusGlyph: KitRowGlyph {
        switch controller.cloudflareState.signInState {
        case .running:
            KitRowGlyph(systemImage: "cloud.fill", tint: .green)
        case .awaitingBrowserSignIn, .provisioningTunnel:
            KitRowGlyph(systemImage: "arrow.triangle.2.circlepath", tint: .blue)
        case .failed:
            KitRowGlyph(systemImage: "exclamationmark.triangle", tint: .caution)
        case .signedOut:
            KitRowGlyph(
                systemImage: "cloud",
                tint: controller.cloudflareState.activeRoute == nil ? .gray : .green
            )
        }
    }
}
