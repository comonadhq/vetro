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
    private var canListen: Bool { words.canListen(on: store) }

    var body: some View {
        Group {
            if editingShortcut {
                recorder
            } else {
                KitSheet(title: "Dictate to a Mac App", onBack: onBack, onClose: store.closeMenuSearch) {
                    KitScrollPage {
                        launch
                        if let result = store.companion.result {
                            KitFooter(text: result.notice)
                        }
                        if let field = store.companionField {
                            command(field)
                            VoiceHelp(store: store, draft: draft)
                        } else {
                            KitFooter(text: nextStep)
                        }
                        KitFooter(text: "Vetro is not made by OpenAI.")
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
        .onChange(of: canListen) { _, ready in if !ready { words.stopListening(on: store) } }
        .onChange(of: store.companion.result) { _, result in
            if result == .inserted { store.closeMenuSearch() }
        }
    }

    private var nextStep: LocalizedStringResource {
        if store.textFocus?.isPassword == true {
            return DictationCancellationReason.passwordField.sentence
        }
        return store.canUseCompanion
            ? "Tap the Skydive text box on the Mac screen, then return here to speak."
            : "Share a display and allow input to use Skydive."
    }

    private var launch: some View {
        KitSection(footer: "Match the shortcut in ChatGPT → Settings → Integrations → Skydive.") {
            KitRow(
                glyph: store.companionGlyph,
                title: "Open the Text Box",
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
                title: "Open the App",
                action: { store.openCompanion(then: nil) },
                trailing: { Image(systemName: "arrow.up.forward.app") }
            )
            .disabled(!store.canUseCompanion)
        }
        .disabled(draft.isRecording || pending)
    }

    private func command(_ field: UInt32) -> some View {
        let request = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return KitSection(footer: "Dictation stays on this device. Check the text in ChatGPT before you send it.") {
            SpokenField(
                draft: draft,
                prompt: "Command",
                spokenPrompt: "Say what to type.",
                identifier: "companion.draft",
                canListen: canListen,
                isEditing: $editing
            ) { touch in
                words.touch(touch, on: store) { store.companionField == field }
            }
            .disabled(pending)
            if !request.isEmpty, (try? AskText(request)) == nil {
                KitFooter(text: "Use one short line for your command.")
            }
            KitRow(
                title: "Type It on the Mac",
                action: { store.insertCompanionDraft(request, field: field) },
                trailing: { Image(systemName: "keyboard") }
            )
            .disabled((try? AskText(request)) == nil || draft.isRecording || pending)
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
        case .needsField: "Tap the Skydive text box on the Mac screen, then return here to speak."
        case .failed: "Check that ChatGPT is up to date and Skydive is available for your account."
        case .unconfirmed: "Check the Mac before trying again. Vetro received no confirmation."
        }
    }
}
