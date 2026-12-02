import AppKit
import SwiftUI

struct HostAppSettingsSectionView: View {
    @Bindable var lifecycleStore: HostAppLifecycleStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(
                "Launch at Startup",
                isOn: Binding(
                    get: { lifecycleStore.isLaunchAtStartupEnabled },
                    set: { lifecycleStore.setLaunchAtStartup($0) }
                )
            )
            .font(.caption)
            .controlSize(.mini)

            if lifecycleStore.needsStartupApprovalGuidance {
                approvalBanner
            }

            if let errorMessage = lifecycleStore.lastLifecycleError {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 8) {
                Button("Check for Updates") {
                    lifecycleStore.checkForUpdates()
                }
                .controlSize(.small)
                .disabled(!lifecycleStore.canCheckForUpdates)

                if lifecycleStore.updateAvailability.isReady {
                    Spacer()
                    Toggle(
                        "Beta",
                        isOn: Binding(
                            get: { lifecycleStore.includesBetaUpdates },
                            set: { lifecycleStore.setIncludesBetaUpdates($0) }
                        )
                    )
                    .font(.caption2)
                    .controlSize(.mini)
                }
            }

            if case let .unconfigured(issue) = lifecycleStore.updateAvailability {
                Text(issue.summaryMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            lifecycleStore.refreshLaunchAtStartupStatus()
        }
    }

    private var approvalBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Approve Vetro Host in System Settings > Login Items.")
                .font(.caption2)
                .foregroundStyle(.orange)
            HStack(spacing: 8) {
                Button("Open Login Items") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.mini)
                Button("Recheck") {
                    lifecycleStore.refreshLaunchAtStartupStatus()
                }
                .controlSize(.mini)
            }
        }
        .padding(6)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }
}
