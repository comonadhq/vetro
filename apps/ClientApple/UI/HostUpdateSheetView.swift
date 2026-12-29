import CoreProtocol
import SwiftUI

struct HostUpdateSheetView: View {
    let store: WorkspaceStore
    let hostName: String
    let onDismiss: () -> Void

    private var updateState: ClientHostUpdateState {
        store.hostUpdateState
    }

    var body: some View {
        KitSheet(
            title: "Mac App Update",
            verbatimSubtitle: hostName,
            onClose: onDismiss
        ) {
            KitScrollPage {
                if let current = updateState.currentVersion {
                    currentVersionSection(current)
                }
                if !store.canTriggerHostUpdate {
                    viewOnlyNoticeSection
                }
                statusSection
                if case let .available(info) = updateState.state, !info.releaseNotesSummary.isEmpty {
                    releaseNotesSection(info.releaseNotesSummary)
                }
                actionsSection
            }
        }
    }

    private func currentVersionSection(_ current: HostUpdateVersionInfo) -> some View {
        KitSection(header: "Installed Version") {
            KitRow(
                glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .blue),
                title: "Current Version"
            ) {
                Text(verbatim: ClientHostUpdateCopy.versionDisplay(current))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(KitPalette.standard.textPrimary.color)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("macUpdate.currentVersion")
        }
    }

    private var viewOnlyNoticeSection: some View {
        KitSection {
            KitRow(
                glyph: KitRowGlyph(systemImage: "hand.raised.fill", tint: .caution),
                title: "Full Control Required",
                subtitle: "Checking and installing Mac updates requires full control."
            )
            .accessibilityIdentifier("macUpdate.viewOnlyNotice")
        }
    }

    private var statusSection: some View {
        KitSection(header: "Update Status") {
            switch updateState.state {
            case .idle:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "arrow.down.circle", tint: .blue),
                    title: "Check for Updates",
                    subtitle: "Asking this Mac to check for signed updates."
                )
                .accessibilityIdentifier("macUpdate.status.idle")
            case .checking:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "arrow.triangle.2.circlepath", tint: .blue),
                    title: "Checking for Updates",
                    subtitle: "Asking this Mac to check for signed updates."
                ) {
                    ProgressView()
                }
                .accessibilityIdentifier("macUpdate.status.checking")
            case .upToDate:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.circle.fill", tint: .green),
                    title: "Vetro for Mac is Up to Date",
                    subtitle: "This Mac is already running the latest signed release."
                )
                .accessibilityIdentifier("macUpdate.status.upToDate")
            case let .available(info):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "arrow.down.circle.fill", tint: .blue),
                    title: "Available Version",
                    subtitle: "Signed update ready to download and install on this Mac."
                ) {
                    Text(verbatim: ClientHostUpdateCopy.versionDisplay(info.available))
                        .font(.body.weight(.semibold).monospacedDigit())
                        .foregroundStyle(KitPalette.standard.textPrimary.color)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("macUpdate.status.available")
            case let .downloading(percent):
                progressRow(
                    title: "Downloading Update",
                    systemImage: "arrow.down.circle",
                    percent: percent,
                    identifier: "macUpdate.status.downloading"
                )
            case let .extracting(percent):
                progressRow(
                    title: "Extracting Update",
                    systemImage: "shippingbox",
                    percent: percent,
                    identifier: "macUpdate.status.extracting"
                )
            case let .readyToInstall(target):
                activityVersionRow(
                    title: "Ready to Install",
                    target: target,
                    systemImage: "checkmark.seal",
                    identifier: "macUpdate.status.readyToInstall"
                )
            case let .installing(target):
                activityVersionRow(
                    title: "Installing Update",
                    target: target,
                    systemImage: "gearshape.2",
                    identifier: "macUpdate.status.installing"
                )
            case .relaunching:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "arrow.clockwise.circle", tint: .blue),
                    title: "Restarting Vetro for Mac",
                    subtitle: "Vetro for Mac is restarting to finish the update. Reconnecting automatically."
                ) {
                    ProgressView()
                }
                .accessibilityIdentifier("macUpdate.status.relaunching")
            case let .unavailable(reason):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: "Updates Unavailable",
                    subtitle: ClientHostUpdateCopy.unavailableMessage(for: reason)
                )
                .accessibilityIdentifier("macUpdate.status.unavailable")
            case let .failed(reason):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: "Update Failed",
                    subtitle: ClientHostUpdateCopy.failureMessage(for: reason)
                )
                .accessibilityIdentifier("macUpdate.status.failed")
            }
        }
    }

    private func progressRow(
        title: LocalizedStringResource,
        systemImage: String,
        percent: UInt8,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            KitRow(
                glyph: KitRowGlyph(systemImage: systemImage, tint: .blue),
                title: title
            ) {
                Text(verbatim: WidgetMacNumbers.percent(Int(percent)))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(KitPalette.standard.textPrimary.color)
            }
            ProgressView(value: Double(min(100, percent)), total: 100)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.bottom, 12)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func activityVersionRow(
        title: LocalizedStringResource,
        target: HostUpdateVersionInfo,
        systemImage: String,
        identifier: String
    ) -> some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: systemImage, tint: .blue),
            title: title,
            verbatimSubtitle: ClientHostUpdateCopy.versionDisplay(target)
        ) {
            ProgressView()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func releaseNotesSection(_ notes: String) -> some View {
        KitSection(header: "Release Notes") {
            Text(verbatim: notes)
                .font(.subheadline)
                .foregroundStyle(KitPalette.standard.textSecondary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.vertical, 12)
                .accessibilityIdentifier("macUpdate.releaseNotes")
        }
    }

    @ViewBuilder
    private var actionsSection: some View {
        let showInstall = if case .available = updateState.state { true } else { false }
        let showCancel = updateState.isCancellable
        let showCheck = !updateState.isBusy
        if showInstall || showCancel || showCheck {
            KitSection(header: "Actions") {
                if showInstall {
                    KitActionRow(title: "Install & Restart") {
                        Task { await store.requestHostUpdateInstall() }
                    }
                    .disabled(!store.canTriggerHostUpdate || updateState.isAwaitingInstallResponse)
                    .accessibilityHint(
                        Text(ClientHostUpdateCopy.installButtonHint(canTrigger: store.canTriggerHostUpdate))
                    )
                    .accessibilityIdentifier("macUpdate.installButton")
                }
                if showCancel {
                    KitActionRow(title: "Cancel Update", role: .destructive) {
                        Task { await store.cancelHostUpdate() }
                    }
                    .disabled(!store.canTriggerHostUpdate)
                    .accessibilityIdentifier("macUpdate.cancelButton")
                }
                if showCheck {
                    KitActionRow(title: updateState.state == .idle ? "Check for Updates" : "Check Again") {
                        Task { await store.requestHostUpdateCheck() }
                    }
                    .disabled(!store.canTriggerHostUpdate)
                    .accessibilityIdentifier("macUpdate.checkButton")
                }
            }
        }
    }
}
