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
            verbatimSubtitle: hostName,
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
        let formattedSize = ClientCareCopy.formatBytes(preview.bundleSizeBytes)
        let notice = ClientCareCopy.preservedDataNotice(for: preview.preservedData)
        let footer: LocalizedStringResource = switch preview.partialSizeReason {
        case nil:
            notice
        case .timeLimit:
            "\(String(localized: notice)) Size scan stopped at the 5-second limit."
        case .unreadableEntries:
            "\(String(localized: notice)) Some folders inside this app could not be read."
        case .timeLimitAndUnreadableEntries:
            "\(String(localized: notice)) Size scan stopped at the 5-second limit and skipped unreadable folders."
        }
        return KitSection(header: "App Preview", footer: footer) {
            KitRow(
                glyph: store.artwork(name: preview.appName, bundle: preview.bundleID).glyph,
                verbatimTitle: preview.appName,
                verbatimSubtitle: preview.bundlePath
            ) {
                Group {
                    if preview.isSizeEstimatePartial {
                        Text("At least \(formattedSize)")
                    } else {
                        Text(verbatim: formattedSize)
                    }
                }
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

    private func resultBannerSection(message: LocalizedStringResource, isWarning: Bool = false) -> some View {
        KitSection(header: isWarning ? "Notice" : "Result") {
            KitRow(
                glyph: KitRowGlyph(
                    systemImage: isWarning ? "exclamationmark.triangle.fill" : "info.circle",
                    tint: isWarning ? .caution : .blue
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
            KitSection(
                header: "Installed Apps",
                note: "Choose an app. You confirm before it moves to the Trash.",
                footer: footer
            ) {
                if appList.apps.isEmpty {
                    if appList.didHitTimeLimit {
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .caution),
                            title: "Scan Timed Out",
                            subtitle: "The 5-second scan ended before any apps were listed. Refresh to try again."
                        )
                    } else {
                        KitRow(
                            title: "No Apps Found",
                            subtitle: "The Mac has no app that Vetro can remove."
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

    private func appListFooter(for appList: CareAppList) -> LocalizedStringResource? {
        let omitted = Int(appList.omittedAppCount)
        return switch (appList.didHitTimeLimit, omitted > 0) {
        case (true, true):
            "Scan stopped at the 5-second limit. \(omitted) more apps omitted for size limit."
        case (true, false):
            "Scan stopped at the 5-second limit. Some installed apps may be missing."
        case (false, true):
            "\(omitted) more apps omitted for size limit."
        case (false, false):
            nil
        }
    }

    @ViewBuilder
    private func appRow(_ app: InstalledAppDescriptor) -> some View {
        let glyph = app.isRemovable
            ? store.artwork(name: app.name, bundle: app.bundleID).glyph
            : KitRowGlyph(systemImage: "lock.fill", tint: .gray)
        let action: (() -> Void)? = app.isRemovable ? {
            Task { await store.requestUninstallPreview(for: app) }
        } : nil
        if let reason = app.denialReason {
            KitRow(
                glyph: glyph,
                verbatimTitle: app.name,
                subtitle: ClientCareCopy.denialReasonLabel(reason),
                action: action
            ) {
                Text(verbatim: ClientCareCopy.formatBytes(app.sizeBytes))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(KitPalette.standard.textSecondary.color)
            }
        } else {
            KitRow(
                glyph: glyph,
                verbatimTitle: app.name,
                verbatimSubtitle: app.bundlePath,
                action: action
            ) {
                Text(verbatim: ClientCareCopy.formatBytes(app.sizeBytes))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(KitPalette.standard.textSecondary.color)
            }
        }
    }
}
