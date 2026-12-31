import SwiftUI

enum VoiceFile: Equatable {
    case missing(String)
    case loading(String, percent: Int)
    case failed(String)
    case ready(String)

    static let reason: LocalizedStringResource =
        "Apple’s speech files let Vetro understand you on this device. Your speech stays here."

    init?(missing: String?, download: DictationDownload?) {
        switch (download, missing) {
        case let (.running(name, percent), _):
            self = .loading(name, percent: percent)
        case let (.ready(name), needed) where needed == nil || needed == name:
            self = .ready(name)
        case let (.failed(name), needed) where needed == nil || needed == name:
            self = .failed(name)
        case let (_, needed?):
            self = .missing(needed)
        default:
            return nil
        }
    }
}

struct VoiceHelp: View {
    let store: WorkspaceStore
    let draft: AskDraft
    var notice: LocalizedStringResource?

    private var file: VoiceFile? {
        VoiceFile(missing: draft.missingLanguage, download: store.productivity.dictationDownload)
    }

    var body: some View {
        Group {
            if draft.failure == .permissionDenied {
                RefusedMicrophoneCard()
            } else {
                if !draft.isRecording, let file {
                    VoiceFileCard(store: store, file: file)
                }
                if let line {
                    KitFooter(text: line)
                        .accessibilityIdentifier("voice.notice")
                }
            }
        }
        .kitAnnouncing(notice ?? draft.problem)
    }

    private var line: LocalizedStringResource? {
        notice ?? (draft.missingLanguage == nil ? draft.problem : nil)
    }
}

private struct VoiceFileCard: View {
    let store: WorkspaceStore
    let file: VoiceFile

    var body: some View {
        KitCard {
            switch file {
            case let .missing(name):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "arrow.down.circle.fill", tint: .blue),
                    title: "\(DictationLanguages.title(of: name)) needs a download.",
                    subtitle: VoiceFile.reason,
                    trailing: { EmptyView() }
                )
                button("Download") { store.downloadDictationLanguage(name) }
            case let .loading(name, percent):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "arrow.down.circle.fill", tint: .blue),
                    title: "Downloading \(DictationLanguages.title(of: name)) (\(percent)%)",
                    trailing: { EmptyView() }
                )
                ProgressView(value: Double(percent), total: 100)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 12)
                    .accessibilityHidden(true)
                button("Stop", action: store.stopDictationDownload)
            case let .failed(name):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: "\(DictationLanguages.title(of: name)) did not download. Check the network and try again.",
                    trailing: { EmptyView() }
                )
                button("Try Again") { store.downloadDictationLanguage(name) }
            case let .ready(name):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark.circle.fill", tint: .green),
                    title: "\(DictationLanguages.title(of: name)) is ready. Tap to speak.",
                    trailing: { EmptyView() }
                )
            }
        }
    }

    private func button(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        KitActionRow(title: title, action: action)
            .accessibilityIdentifier("voice.file")
    }
}
