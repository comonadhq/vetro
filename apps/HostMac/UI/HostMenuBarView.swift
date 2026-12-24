import AppKit
import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct HostMenuBarView: View {
    @Bindable var controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    @Binding var settingsRoute: HostSettingsRoute
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusHeader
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
        .task {
            await controller.recheckPermissions()
            lifecycleStore.refreshLaunchAtStartupStatus()
        }
        .padding(14)
        .frame(width: 320)
        .background(palette.canvas.color)
    }

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HostConnectStatusView(
                controller: controller,
                lifecycleStore: lifecycleStore,
                stepOnThisScreen: .pairDevice,
                openRoute: openSettings
            )
            if let errorMessage = controller.lastErrorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(palette.textDestructive.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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
            if controller.activePeerName != nil {
                KitValueRow(title: "Connection", value: routeName)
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
            if controller.sharing.wish != .notSet {
                Button {
                    openSettings(.pairDevice)
                } label: {
                    Label("Pair Device", systemImage: "qrcode")
                }
                .buttonStyle(.kit(.prominent))
            }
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
            Text("Vetro for Mac \(lifecycleStore.versionDisplayString)")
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

    private func openSettings(_ route: HostSettingsRoute) {
        settingsRoute = route
        openWindow(id: HostSettingsView.windowID)
        NSApplication.shared.activate()
    }
}

private extension HostMenuBarView {
    var routeName: String {
        switch controller.activeTransportKind {
        case .localNetwork: "This network"
        case .tailscaleDirect: "Tailscale"
        case .cloudflareNamedTunnel: "Cloudflare"
        case .cloudflareQuickTunnel: "Quick Tunnel"
        }
    }
}
