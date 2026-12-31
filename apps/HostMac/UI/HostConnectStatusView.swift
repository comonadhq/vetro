import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct HostConnectStatusView: View {
    let controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    var stepsOnThisScreen: Set<HostConnectStep> = []
    var showsStatusEdge = false
    @Environment(\.pixelLength) private var pixel
    let openRoute: (HostSettingsRoute) -> Void
    @State private var isAskingToStartAgain = false

    private var status: HostConnectStatus {
        controller.connectStatus(needsLoginItemApproval: lifecycleStore.needsStartupApprovalGuidance)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: KitMetrics.tileGap) {
                KitGlyphTile(systemImage: status.systemImage, tint: status.tint, size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.line)
                        .font(.headline)
                        .foregroundStyle(palette.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = status.detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            }
            if let step = status.step, !stepsOnThisScreen.contains(step) {
                Button(step.title) { perform(step) }
                    .buttonStyle(.kit(.prominent))
                    .disabled(controller.isChecking(for: step))
            }
        }
        .overlay(alignment: .topLeading) {
            if showsStatusEdge {
                Rectangle().fill(status.tint.color)
                    .frame(height: pixel)
                    .offset(y: -7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("host.connectStatus")
        .confirmationDialog(
            "Start again with a new key?",
            isPresented: $isAskingToStartAgain,
            titleVisibility: .visible
        ) {
            Button("Start Again", role: .destructive) {
                Task { await controller.startAgainWithANewKey() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each device that you paired with this Mac must pair again.")
        }
        .task {
            await refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await refresh()
                await controller.askAgainForTheLocalNetwork()
            }
        }
    }

    private func refresh() async {
        lifecycleStore.refreshLaunchAtStartupStatus()
        await controller.recheckPermissions()
    }

    private func signIn(with action: RemoteSetupAction) {
        openRoute(HostSettingsRoute(.tailscaleAccount))
        Task { await controller.performRemoteSetupAction(action) }
    }

    private func perform(_ step: HostConnectStep) {
        switch step {
        case .startSharing:
            Task { await controller.turnSharingOn() }
        case .tryAgain:
            Task { await controller.reconcileSharing() }
        case .startAgain:
            isAskingToStartAgain = true
        case .pairDevice:
            openRoute(.pairDevice)
        case .continueSetup:
            controller.sharing.setup.services.showWindow()
        case .renewTailscale:
            signIn(with: .renew)
        case .retryTailscale:
            signIn(with: .retry)
        case .signInToTailscaleAgain:
            signIn(with: .signInAgain)
        case .openAdminConsole:
            Task { await controller.performRemoteSetupAction(.openAdminConsole) }
        case .openNetworkSettings, .openLocalNetwork, .allowScreenRecording, .openScreenRecording, .checkScreen,
             .askForScreenAgain, .restartVetro, .openAccessibility, .openLoginItems:
            controller.takePermissionStep(step)
        }
    }
}

struct MissingPermissionCard: View {
    let controller: HostSessionController

    var body: some View {
        VStack(spacing: 0) {
            if let status = controller.missingPermission, let step = status.step {
                KitCard {
                    HStack(alignment: .top, spacing: KitMetrics.tileGap) {
                        KitGlyphTile(systemImage: status.systemImage, tint: status.tint, size: 30)
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(status.line)
                                    .foregroundStyle(palette.textPrimary.color)
                                if let detail = status.detail {
                                    Text(detail)
                                        .foregroundStyle(palette.textSecondary.color)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            Button(step.title) { controller.takePermissionStep(step) }
                                .buttonStyle(.kit())
                                .disabled(controller.isChecking(for: step))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                }
                .accessibilityIdentifier("host.missingPermission")
            }
        }
        .watchesPermissions(of: controller)
    }
}

extension HostConnectStatus {
    var tint: KitTint {
        switch tone {
        case .ready: .green
        case .limited: .caution
        case .blocked: .gray
        }
    }

    var systemImage: String {
        switch tone {
        case .ready: "checkmark"
        case .limited: "exclamationmark.triangle.fill"
        case .blocked: "iphone.slash"
        }
    }
}
