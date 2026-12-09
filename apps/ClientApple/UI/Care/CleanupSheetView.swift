import CoreProtocol
import SwiftUI

struct CleanupSheetView: View {
    let store: WorkspaceStore
    let hostName: String
    let onDismiss: () -> Void

    var body: some View {
        KitSheet(
            title: "Clear Caches",
            subtitle: hostName,
            onClose: onDismiss
        ) {
            KitScrollPage {
                if store.careState.isLoading {
                    loadingSection
                } else if let preview = store.careState.cleanupPreview {
                    if let message = store.careState.statusMessage {
                        previewStatusBannerSection(message: message)
                    }
                    previewSummarySection(preview)
                    previewEntriesSection(preview)
                    if !preview.skippedEntries.isEmpty || preview.omittedSkippedCount > 0 {
                        skippedSection(
                            entries: preview.skippedEntries,
                            omittedCount: preview.omittedSkippedCount
                        )
                    }
                    actionButtonsSection(preview)
                } else if let message = store.careState.statusMessage {
                    resultSection(message: message)
                    if let result = store.careState.lastResult,
                       !result.skippedEntries.isEmpty || result.omittedSkippedCount > 0 {
                        skippedSection(
                            entries: result.skippedEntries,
                            omittedCount: result.omittedSkippedCount
                        )
                    }
                } else {
                    emptySection
                }
            }
        }
    }

    private var loadingSection: some View {
        KitSection(header: "Scanning Mac Caches") {
            KitRow(
                glyph: KitRowGlyph(systemImage: "sparkles", tint: .blue),
                title: "Building Preview",
                subtitle: "Checking ~/Library/Caches and ~/Library/Logs. Nothing is deleted yet."
            ) {
                ProgressView()
            }
            .accessibilityIdentifier("care.cleanup.loading")
        }
    }

    private func previewSummarySection(_ preview: CleanupPreviewPayload) -> some View {
        let totalText = ClientCareCopy.formatBytes(preview.totalBytes)
        let count = preview.entries.count
        let subtitle = preview.omittedEntryCount > 0
            ? "\(count) listed, \(preview.omittedEntryCount) more omitted for size limit."
            : "\(count) file\(count == 1 ? "" : "s") ready to remove."
        let footer: String = if preview.didHitTimeLimit {
            preview.entries.isEmpty
                ? "Scan stopped at the 5-second limit. Refresh to scan again."
                : "Scan stopped at the 5-second limit. Confirm removes only the listed files."
        } else {
            "Removes regular files in ~/Library/Caches and ~/Library/Logs only. Documents stay untouched."
        }
        return KitSection(header: "Cleanup Preview", footer: footer) {
            KitRow(
                glyph: KitRowGlyph(systemImage: "trash", tint: .orange),
                title: "Space to Free",
                subtitle: subtitle
            ) {
                Text(totalText)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(KitPalette.standard.textPrimary.color)
            }
            .accessibilityIdentifier("care.cleanup.total")
        }
    }

    private func previewEntriesSection(_ preview: CleanupPreviewPayload) -> some View {
        KitSection(header: "Files in This Preview") {
            if preview.entries.isEmpty {
                if preview.didHitTimeLimit {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .orange),
                        title: "Scan Timed Out",
                        subtitle: "The 5-second scan ended before any removable files were listed."
                    )
                } else {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "checkmark.circle", tint: .green),
                        title: "Nothing to Clear",
                        subtitle: "No removable cache or log files were found."
                    )
                }
            } else {
                ForEach(Array(preview.entries.enumerated()), id: \.offset) { _, entry in
                    KitRow(
                        title: URL(fileURLWithPath: entry.path).lastPathComponent,
                        subtitle: entry.path
                    ) {
                        Text(ClientCareCopy.formatBytes(entry.sizeBytes))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(KitPalette.standard.textSecondary.color)
                    }
                }
            }
        }
    }

    private func skippedSection(entries: [CareSkippedEntry], omittedCount: UInt32) -> some View {
        let footer = omittedCount > 0
            ? "\(omittedCount) more protected or unreadable path\(omittedCount == 1 ? "" : "s") skipped."
            : "Protected, Apple-owned, symlink, and unreadable paths stay on this Mac."
        return KitSection(header: "Skipped Paths", footer: footer) {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, item in
                KitRow(
                    glyph: KitRowGlyph(systemImage: "hand.raised", tint: .gray),
                    title: item.path,
                    subtitle: ClientCareCopy.denialReasonLabel(item.reason)
                )
            }
        }
    }

    private func actionButtonsSection(_ preview: CleanupPreviewPayload) -> some View {
        let fileCount = preview.entries.count
        let sizeText = ClientCareCopy.formatBytes(preview.totalBytes)
        let confirmTitle = store.careState.isConfirming
            ? "Removing Listed Files…"
            : "Remove \(fileCount) File\(fileCount == 1 ? "" : "s") (\(sizeText))"
        let tappedPreviewID = preview.previewID
        return KitSection {
            if !preview.entries.isEmpty {
                KitActionRow(title: confirmTitle, role: .destructive) {
                    Task { await store.confirmCleanupPreview(previewID: tappedPreviewID) }
                }
                .disabled(store.careState.isConfirming)
                .accessibilityIdentifier("care.cleanup.confirmButton")
            }
            KitActionRow(title: "Refresh Preview") {
                Task { await store.requestCleanupPreview() }
            }
            .disabled(store.careState.isConfirming)
            KitActionRow(title: "Cancel") {
                Task { await store.closeCareSheet(expectedPreviewID: tappedPreviewID) }
            }
            .disabled(store.careState.isConfirming)
            .accessibilityIdentifier("care.cleanup.cancelButton")
        }
    }

    private func previewStatusBannerSection(message: String) -> some View {
        KitSection(header: "Notice") {
            KitRow(
                glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                title: message
            )
            .accessibilityIdentifier("care.cleanup.statusBanner")
        }
    }

    private func resultSection(message: String) -> some View {
        let isSuccess = store.careState.lastResult?.status == .done
        return KitSection(header: isSuccess ? "Result" : "Notice") {
            KitRow(
                glyph: KitRowGlyph(
                    systemImage: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    tint: isSuccess ? .green : .orange
                ),
                title: message
            )
            KitActionRow(title: "Scan Again") {
                Task { await store.requestCleanupPreview() }
            }
        }
    }

    private var emptySection: some View {
        KitSection {
            KitActionRow(title: "Scan Caches & Logs") {
                Task { await store.requestCleanupPreview() }
            }
        }
    }
}
