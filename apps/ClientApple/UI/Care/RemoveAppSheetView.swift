import CoreProtocol
import SwiftUI

struct RemoveAppSheetView: View {
    let store: WorkspaceStore
    let hostName: String
    let onDismiss: () -> Void

    var body: some View {
        let preview = store.careState.uninstallPreview
        KitSheet(
            title: preview == nil ? "Remove App" : "Confirm App Removal",
            subtitle: hostName,
            onBack: (preview == nil || store.careState.isConfirming) ? nil : {
                if let tappedPreviewID = preview?.previewID {
                    Task { await store.cancelCarePreview(previewID: tappedPreviewID) }
                }
            },
            onClose: onDismiss
        ) {
            KitScrollPage {
                if store.careState.isLoading {
                    loadingSection
                } else if let preview {
                    if let message = store.careState.statusMessage {
                        resultBannerSection(message: message, isWarning: true)
                    }
                    uninstallPreviewSection(preview)
                    uninstallActionsSection(preview)
                } else {
                    if let message = store.careState.statusMessage {
                        resultBannerSection(message: message, isWarning: store.careState.lastResult == nil)
                    }
                    appListSection
                }
            }
        }
    }

    private var loadingSection: some View {
        KitSection(header: "Reading Mac Apps") {
            KitRow(
                glyph: KitRowGlyph(systemImage: "square.stack.3d.up", tint: .blue),
                title: "Loading Applications",
                subtitle: "Checking installed apps. Nothing is removed yet."
            ) {
                ProgressView()
            }
            .accessibilityIdentifier("care.uninstall.loading")
        }
    }

    private func uninstallPreviewSection(_ preview: UninstallPreviewPayload) -> some View {
        let sizeText = preview.isSizeEstimatePartial
            ? "At least \(ClientCareCopy.formatBytes(preview.bundleSizeBytes))"
            : ClientCareCopy.formatBytes(preview.bundleSizeBytes)
        let notice = ClientCareCopy.preservedDataNotice(for: preview.preservedData)
        let footer: String = switch preview.partialSizeReason {
        case nil:
            notice
        case .timeLimit:
            "\(notice) Size scan stopped at the 5-second limit."
        case .unreadableEntries:
            "\(notice) Some folders inside this app could not be read."
        case .timeLimitAndUnreadableEntries:
            "\(notice) Size scan stopped at the 5-second limit and skipped unreadable folders."
        }
        return KitSection(header: "App Preview", footer: footer) {
            KitRow(
                glyph: KitRowGlyph(systemImage: "app.badge.checkmark", tint: .orange),
                title: preview.appName,
                subtitle: preview.bundlePath
            ) {
                Text(sizeText)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(KitPalette.standard.textPrimary.color)
            }
            .accessibilityIdentifier("care.uninstall.previewApp")

            KitRow(
                glyph: KitRowGlyph(systemImage: "shield.lefthalf.filled", tint: .green),
                title: "Kept on This Mac",
                subtitle: "Documents, containers, and caches stay untouched."
            )
            .accessibilityIdentifier("care.uninstall.preservedData")
        }
    }

    private func uninstallActionsSection(_ preview: UninstallPreviewPayload) -> some View {
        let tappedPreviewID = preview.previewID
        return KitSection {
            KitActionRow(
                title: store.careState.isConfirming
                    ? "Moving to Trash…"
                    : "Move \(preview.appName) to Trash",
                role: .destructive
            ) {
                Task { await store.confirmUninstallPreview(previewID: tappedPreviewID) }
            }
            .disabled(store.careState.isConfirming)
            .accessibilityIdentifier("care.uninstall.confirmButton")

            KitActionRow(title: "Cancel") {
                Task { await store.cancelCarePreview(previewID: tappedPreviewID) }
            }
            .disabled(store.careState.isConfirming)
            .accessibilityIdentifier("care.uninstall.cancelButton")
        }
    }

    private func resultBannerSection(message: String, isWarning: Bool = false) -> some View {
        KitSection(header: isWarning ? "Notice" : "Result") {
            KitRow(
                glyph: KitRowGlyph(
                    systemImage: isWarning ? "exclamationmark.triangle.fill" : "info.circle",
                    tint: isWarning ? .orange : .blue
                ),
                title: message
            )
            .accessibilityIdentifier("care.uninstall.statusBanner")
        }
    }

    @ViewBuilder
    private var appListSection: some View {
        if let appList = store.careState.installedApps {
            let footer = appListFooter(for: appList)
            KitSection(header: "Installed Apps", footer: footer) {
                if appList.apps.isEmpty {
                    if appList.didHitTimeLimit {
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .orange),
                            title: "Scan Timed Out",
                            subtitle: "The 5-second scan ended before any apps were listed. Refresh to try again."
                        )
                    } else {
                        KitRow(
                            title: "No Apps Found",
                            subtitle: "No installed app bundles were found in Applications."
                        )
                    }
                } else {
                    ForEach(appList.apps, id: \.bundlePath) { app in
                        appRow(app)
                    }
                }
            }
            KitSection {
                KitActionRow(title: "Refresh App List") {
                    Task { await store.requestCareAppList() }
                }
            }
        } else {
            KitSection {
                KitActionRow(title: "Load Installed Apps") {
                    Task { await store.requestCareAppList() }
                }
            }
        }
    }

    private func appListFooter(for appList: CareAppList) -> String {
        let omitted = appList.omittedAppCount
        let omittedText = "\(omitted) more app\(omitted == 1 ? "" : "s") omitted for size limit."
        switch (appList.didHitTimeLimit, omitted > 0) {
        case (true, true):
            return "Scan stopped at the 5-second limit. \(omittedText)"
        case (true, false):
            return "Scan stopped at the 5-second limit. Some installed apps may be missing."
        case (false, true):
            return omittedText
        case (false, false):
            return "Select an app to preview its bundle before moving it to the Trash."
        }
    }

    private func appRow(_ app: InstalledAppDescriptor) -> some View {
        let subtitle: String = if let reason = app.denialReason {
            ClientCareCopy.denialReasonLabel(reason)
        } else {
            app.bundlePath
        }
        return KitRow(
            glyph: KitRowGlyph(
                systemImage: app.isRemovable ? "app" : "lock.fill",
                tint: app.isRemovable ? .blue : .gray
            ),
            title: app.name,
            subtitle: subtitle,
            action: app.isRemovable ? {
                Task { await store.requestUninstallPreview(for: app) }
            } : nil
        ) {
            Text(ClientCareCopy.formatBytes(app.sizeBytes))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(KitPalette.standard.textSecondary.color)
        }
    }
}
