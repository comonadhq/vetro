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
            }
            PairingApprovalCard(approvals: controller.pendingPairingApprovals, controller: controller)
            sessionCard
            Button {
                controller.ask.services.panel.show(controller)
            } label: {
                Label("Ask Vetro on This Mac", systemImage: "sparkle.magnifyingglass")
            }
            .buttonStyle(.kit())
            .accessibilityIdentifier("host.desktopAsk")
            actions
            footer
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
                stepsOnThisScreen: [.pairDevice],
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
                        openSettings(HostSettingsRoute(.gestureShortcuts))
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

    private var sessionCard: some View {
        KitCard {
            KitRow(title: HostFunction.viewOnly.title, subtitle: controller.isViewOnly ? "On" : "Off") {
                Button("Change…") { openSettings(HostSettingsRoute(.viewOnly)) }
                    .buttonStyle(.kit())
                    .accessibilityLabel("Change View-Only")
            }
            if controller.activePeerName != nil {
                KitValueRow(title: "Connection", value: routeName)
            }
            if controller.isPhoneMicrophoneOn {
                KitRow(title: "Phone Microphone", subtitle: "On") {
                    Button("Stop") { controller.stopPhoneMicrophone() }
                        .buttonStyle(.kit())
                        .accessibilityLabel("Stop the Phone Microphone")
                }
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
                NSApplication.shared.terminate(nil)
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
