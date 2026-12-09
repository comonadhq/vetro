import AppKit
import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct HostMenuBarView: View {
    @Bindable var controller: HostSessionController
    let version: String
    @Binding var settingsRoute: HostSettingsRoute
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusHeader
            if controller.accessibilityBannerMessage != nil || controller.screenRecordingBannerMessage != nil {
                permissionBanners
            }
            if controller.hasVisibleGestureShortcutAlert {
                gestureShortcutWarningBanner
            } else if controller.hasDismissedGestureShortcutAlert {
                dismissedShortcutWarningRow
            }
            PairingApprovalCard(approvals: controller.pendingPairingApprovals, controller: controller)
            sessionCard
            actions
            footer
        }
        .padding(14)
        .frame(width: 320)
        .background(palette.canvas.color)
    }

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: KitMetrics.tileGap) {
                KitGlyphTile(
                    systemImage: "desktopcomputer",
                    tint: controller.isHosting ? .green : .gray,
                    size: 30
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("Vetro for Mac")
                        .font(.headline)
                        .foregroundStyle(palette.textPrimary.color)
                    Text(statusLine)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if controller.isSharingBadgeVisible {
                    Label(controller.isViewOnly ? "View-Only" : "Sharing", systemImage: "record.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Self.sharingBadgeTone(isViewOnly: controller.isViewOnly).color)
                }
            }
            if let errorMessage = controller.lastErrorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(palette.textDestructive.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var permissionBanners: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message = controller.accessibilityBannerMessage {
                permissionBanner(
                    message,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange,
                    settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )
            }
            if let message = controller.screenRecordingBannerMessage {
                permissionBanner(
                    message,
                    systemImage: "video.slash.fill",
                    tint: .gray,
                    settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                )
            }
        }
    }

    private func permissionBanner(
        _ message: String,
        systemImage: String,
        tint: KitTint,
        settingsURL: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: systemImage)
                .font(.callout)
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Open System Settings") {
                    if let url = URL(string: settingsURL) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.kit())
                Button("Recheck") {
                    Task { await controller.recheckPermissions() }
                }
                .buttonStyle(.kit())
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.color.opacity(0.14), in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
    }

    @ViewBuilder
    private var gestureShortcutWarningBanner: some View {
        if let summary = controller.gestureShortcutMenuSummary {
            VStack(alignment: .leading, spacing: 8) {
                Label(summary, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Details") {
                        openSettings(HostSettingsRoute(pane: .permissions))
                    }
                    .buttonStyle(.kit())
                    Button("Dismiss") {
                        controller.dismissGestureShortcutWarning()
                    }
                    .buttonStyle(.kit())
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                KitTint.orange.color.opacity(0.14),
                in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous)
            )
        }
    }

    private var dismissedShortcutWarningRow: some View {
        HStack(spacing: 8) {
            Label("Gesture shortcut warning dismissed", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(palette.textSecondary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Show") {
                controller.reopenGestureShortcutWarning()
            }
            .buttonStyle(.kit())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(palette.card.color, in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
    }

    private var sessionCard: some View {
        KitCard {
            KitRow(title: "View-Only", subtitle: "Clients can watch this Mac but not control it.") {
                Toggle(
                    "View-Only",
                    isOn: Binding(
                        get: { controller.isViewOnly },
                        set: { next in Task { await controller.setViewOnly(next) } }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(controller.isForcedViewOnly)
            }
            if let sas = controller.activeShortAuthenticationString {
                KitValueRow(title: "Session Code", value: sas)
            }
            if let surfaceSummary = controller.surfaceStatusSummary {
                KitValueRow(title: "Screen", value: surfaceSummary)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                openSettings(.pairDevice)
            } label: {
                Label("Pair Device", systemImage: "qrcode")
            }
            .buttonStyle(.kit(.prominent))
            Button {
                openSettings(.remoteAccess)
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .buttonStyle(.kit())
        }
    }

    private var footer: some View {
        HStack {
            Text(version)
                .font(.caption)
                .foregroundStyle(palette.textSecondary.color)
            Spacer()
            Button("Quit") {
                Task {
                    await controller.shutdownForTermination()
                    NSApplication.shared.terminate(nil)
                }
            }
            .buttonStyle(.kit())
        }
    }

    static func sharingBadgeTone(isViewOnly: Bool) -> KitTone {
        isViewOnly ? palette.textCaution : palette.textDestructive
    }

    private func openSettings(_ route: HostSettingsRoute) {
        settingsRoute = route
        openWindow(id: HostSettingsView.windowID)
        NSApplication.shared.activate()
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
