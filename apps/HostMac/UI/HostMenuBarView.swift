import AppKit
import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct HostMenuBarView: View {
    @Bindable var controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    @Binding var settingsRoute: HostSettingsRoute
    @Environment(\.openWindow) private var openWindow
    @State private var showsNotifications = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusHeader
            if controller.hasVisibleGestureShortcutAlert {
                gestureShortcutWarningBanner
            }
            PairingApprovalCard(approvals: controller.pendingPairingApprovals, controller: controller)
            if controller.ask.services.isListening {
                listeningCard
            }
            if showsControls {
                sessionCard
            }
            if showsControls || controller.ask.isOn {
                Button {
                    controller.ask.services.panel.show(controller)
                } label: {
                    HStack(spacing: 6) {
                        Label("Ask Vetro on This Mac", systemImage: "sparkle.magnifyingglass")
                        KitBetaMark()
                    }
                }
                .buttonStyle(.kit())
                .accessibilityIdentifier("host.desktopAsk")
            }
            if controller.ask.isOn, controller.ask.services.assistant.updates.available != nil {
                Button { openSettings(HostSettingsRoute(.askAdvanced)) } label: {
                    Label("Model Update Available", systemImage: "arrow.down.circle.fill")
                }.buttonStyle(.kit())
            }
            actions
            footer
        }
        .padding(14)
        .frame(width: 320)
        .background(palette.canvas.color)
        .tint(KitTint.blue.color)
        .modifier(VetroOptics())
        .task { await controller.checkScreenFromTheMenu() }
    }

    private var showsControls: Bool {
        guard case .loaded(count: 0) = controller.shownDevices else {
            return true
        }
        return controller.activeSessionID != nil
    }

    private var setupStep: HostSetupStep? {
        controller.setupPage?.step
    }

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HostConnectStatusView(
                controller: controller,
                lifecycleStore: lifecycleStore,
                openRoute: openSettings
            )
            if let setupStep, controller.connectStatus(needsLoginItemApproval: false).step == .continueSetup {
                Text("Step \(setupStep.rawValue) of \(HostSetupStep.allCases.count). \(setupStep.title)")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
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
                KitTint.caution.color.opacity(0.14),
                in: .rect(cornerRadius: KitRadius.outer, style: .continuous)
            )
        }
    }

    private var listeningCard: some View {
        let isOpen = controller.ask.services.hasOpenMicrophone
        return KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "mic.fill", tint: isOpen ? .red : .blue),
                title: isOpen ? "Vetro is listening" : "Vetro is about to listen",
                subtitle: controller.ask.services.desktop.audioInput?.name
            ) {
                Button("Stop") { controller.ask.services.stopListening() }
                    .buttonStyle(.kit())
                    .accessibilityLabel("Stop listening")
                    .accessibilityIdentifier("host.stopListening")
            }
        }
    }

    private var sessionCard: some View {
        KitCard(reflectsPointer: true) {
            KitRow(title: HostFunction.viewOnly.title, subtitle: controller.isViewOnly ? "On" : "Off") {
                Button("Change…") { openSettings(HostSettingsRoute(.viewOnly)) }
                    .buttonStyle(.kit())
                    .accessibilityLabel("Change View-Only")
            }
            if controller.activePeerName != nil {
                KitValueRow(title: "Connection", value: routeName)
            }
            if let app = controller.ask.services.link.front {
                KitRow(title: "Assistant · \(app.app.name)", subtitle: controller.ask.services.link.accessSummary) {
                    Button("Disconnect") { controller.ask.services.link.disconnect() }
                        .buttonStyle(.kit())
                        .accessibilityIdentifier("desktopAsk.disconnect")
                }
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
            if controller.sharing.setup.isOpen {
                if controller.connectStatus(needsLoginItemApproval: false).step != .continueSetup {
                    Button(HostConnectStep.continueSetup.title) {
                        controller.sharing.setup.services.showWindow()
                    }
                    .buttonStyle(.kit())
                }
            } else if controller.shownDevices != .loaded(count: 0) {
                Button {
                    openSettings(.pairDevice)
                } label: {
                    Label("Pair Device", systemImage: "qrcode")
                }
                .buttonStyle(.kit())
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
            Button { showsNotifications.toggle() } label: {
                NotificationsLabel(history: controller.history).labelStyle(.iconOnly)
            }
            .buttonStyle(.kit())
            .accessibilityIdentifier("notifications.open")
            .popover(isPresented: $showsNotifications) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Notifications").font(.headline)
                        Spacer()
                        ClearHistoryButton(history: controller.history)
                    }
                    .padding(.horizontal)
                    NotificationList(history: controller.history, names: deviceNames)
                }
                .padding(.vertical)
                .frame(width: 320, height: 380)
            }
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.kit())
        }
    }

    private var deviceNames: [String: String] {
        Dictionary(controller.pairedPeers.map { ($0.publicKeyHex, $0.name) }, uniquingKeysWith: { first, _ in first })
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
        case .tailscaleDirect: String(localized: MacWay.tailscale.name)
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel: String(localized: MacWay.cloudflare.name)
        }
    }
}
