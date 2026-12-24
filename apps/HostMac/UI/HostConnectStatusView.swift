import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct HostConnectStatusView: View {
    let controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    var stepOnThisScreen: HostConnectStep?
    let openRoute: (HostSettingsRoute) -> Void

    private var status: HostConnectStatus {
        controller.connectStatus(needsLoginItemApproval: lifecycleStore.needsStartupApprovalGuidance)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: KitMetrics.tileGap) {
                KitGlyphTile(systemImage: status.systemImage, tint: status.tint, size: 30)
                Text(status.line)
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            }
            if let step = status.step, step != stepOnThisScreen {
                Button(step.title) { perform(step) }
                    .buttonStyle(.kit(.prominent))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("host.connectStatus")
    }

    private func perform(_ step: HostConnectStep) {
        if let settingsURL = step.settingsURL.flatMap(URL.init(string:)) {
            NSWorkspace.shared.open(settingsURL)
            return
        }
        switch step {
        case .startSharing:
            Task { await controller.turnSharingOn() }
        case .tryAgain:
            Task { await controller.reconcileSharing() }
        case .pairDevice:
            openRoute(.pairDevice)
        case .openSetup, .openNetworkSettings, .openScreenRecording, .openAccessibility, .openLoginItems:
            openRoute(.remoteAccess)
        }
    }
}

extension HostConnectStatus {
    var tint: KitTint {
        switch tone {
        case .ready: .green
        case .limited: .orange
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
