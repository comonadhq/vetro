import CoreProtocol
import SwiftUI

struct CompanionSheet: View {
    let store: WorkspaceStore
    let onBack: () -> Void

    @State private var words = CompanionWords()
    @State private var shortcut: ShortcutKeyStroke?
    @State private var editingShortcut = false
    @State private var invalidShortcut = false
    @FocusState private var editing: Bool

    private var draft: AskDraft { words.draft }
    private var key: ShortcutKeyStroke { shortcut ?? store.companionShortcut }
    private var pending: Bool { store.companion.pending != nil }
    private var canListen: Bool {
        store.companionField != nil && !pending && store.isActiveOrAsking && !store.isDictationInUse
            && !store.isMicrophoneRunning
    }

    var body: some View {
        Group {
            if editingShortcut {
                recorder
            } else {
                KitSheet(title: "Skydive", onBack: onBack, onClose: store.closeMenuSearch) {
                    KitScrollPage {
                        launch
                        if let result = store.companion.result {
                            KitFooter(text: result.notice)
                        }
                        if let field = store.companionField {
                            command(field)
                            if draft.failure == .permissionDenied {
                                RefusedMicrophoneCard()
                            } else if let problem = draft.problem {
                                KitFooter(text: problem)
                            }
                        } else {
                            KitFooter(
                                text: store.canUseCompanion
                                    ? "Tap the Skydive text box on the Mac screen, then return here to dictate."
                                    : "Share a display and allow input to use Skydive."
                            )
                        }
                    }
                }
            }
        }
        .onDisappear {
            words.forget()
            store.clearCompanion()
        }
        .onChange(of: store.askContext, initial: true) { old, context in
            words.contextChanged(to: context)
            if old != context { store.clearCompanion() }
        }
        .onChange(of: store.companionField, initial: true) { words.fieldChanged(to: $1) }
        .onChange(of: store.canUseCompanion) { _, ready in if !ready { store.clearCompanion() } }
        .onChange(of: canListen) { _, ready in if !ready { draft.cancel() } }
        .onChange(of: store.companion.result) { _, result in
            if result == .inserted { store.closeMenuSearch() }
        }
    }

    private var launch: some View {
        KitSection(footer: "Match the shortcut in ChatGPT → Settings → Integrations → Skydive.") {
            KitRow(
                glyph: store.companionGlyph,
                title: "Open Skydive",
                verbatimSubtitle: key.shown?.legend,
                action: { store.openCompanion(then: key) },
                trailing: { if pending { ProgressView() } }
            )
            .disabled(!store.canUseCompanion)
            .accessibilityIdentifier("companion.open")
            KitRow(
                title: "Change Shortcut",
                action: { editingShortcut = true },
                trailing: { KitChevron() }
            )
            KitRow(
                glyph: store.artwork(name: "ChatGPT", bundle: CompanionCommand.applicationID).glyph,
                title: "Open ChatGPT",
                action: { store.openCompanion(then: nil) },
                trailing: { Image(systemName: "arrow.up.forward.app") }
            )
            .disabled(!store.canUseCompanion)
        }
        .disabled(draft.isRecording || pending)
    }

    private func command(_ field: UInt32) -> some View {
        @Bindable var draft = draft
        let words = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return KitSection(footer: "Dictation stays on this device. Check the text in ChatGPT before you send it.") {
            DraftDictation(
                store: store,
                draft: draft,
                canListen: canListen,
                allowed: { store.companionField == field && !pending },
                resignFocus: { editing = false }
            )
            .accessibilityIdentifier("companion.dictate")
            TextField("Command", text: $draft.text, axis: .vertical)
                .focused($editing)
                .disabled(draft.isRecording || pending)
                .lineLimit(2 ... 6)
                .padding(KitMetrics.rowInset)
                .accessibilityIdentifier("companion.draft")
            if !words.isEmpty, (try? AskText(words)) == nil {
                KitFooter(text: "Use one short line for your command.")
            }
            KitRow(
                title: "Type in ChatGPT",
                action: { store.insertCompanionDraft(words, field: field) },
                trailing: { Image(systemName: "keyboard") }
            )
            .disabled((try? AskText(words)) == nil || draft.isRecording || pending)
            .accessibilityIdentifier("companion.insert")
        }
    }

    private func closeRecorder() {
        editingShortcut = false
    }

    private var recorder: some View {
        KitSheet(title: "Change Shortcut", onBack: closeRecorder, onClose: store.closeMenuSearch) {
            if invalidShortcut {
                KitFooter(text: "Use Control, Option or Command with a letter or Space.")
            }
            ShortcutRecorderView(old: OwnShortcut(name: "", keyStroke: key), showsName: false) { saved in
                guard CompanionCommand.canOpen(with: saved.keyStroke) else {
                    invalidShortcut = true
                    return
                }
                store.saveCompanionShortcut(saved.keyStroke)
                shortcut = saved.keyStroke
                invalidShortcut = false
                editingShortcut = false
            }
        }
    }
}

private extension CompanionResult {
    var notice: LocalizedStringResource {
        switch self {
        case .opened: "Choose Skydive beside your profile in ChatGPT."
        case .shortcutSent: "Shortcut sent. Check that Skydive opened on the Mac."
        case .inserted: "Check the text in ChatGPT."
        case .notInstalled: "Install the latest ChatGPT desktop app on this Mac first."
        case .blocked: "Share a display and allow input to use Skydive."
        case .needsField: "Tap the Skydive text box on the Mac screen, then return here to dictate."
        case .failed: "Check that ChatGPT is up to date and Skydive is available for your account."
        case .unconfirmed: "Check the Mac before trying again. Vetro received no confirmation."
        }
    }
}
