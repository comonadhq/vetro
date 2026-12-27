import CoreProtocol
import SwiftUI

struct AskComposer: View {
    let store: WorkspaceStore
    let onBack: () -> Void
    let start: (String) -> Void

    @State private var draft = AskDraft()
    @FocusState private var isEditing: Bool

    private var canListen: Bool {
        store.canAsk && store.isSceneActive && !store.isDictationInUse && !store.isMicrophoneRunning
    }

    var body: some View {
        KitSheet(title: "Ask Vetro", onBack: onBack, onClose: store.closeMenuSearch) {
            KitScrollPage {
                KitSection(footer: "Separate steps with “then”. You review each action before it runs.") {
                    TextField("What should the Mac do?", text: $draft.text, axis: .vertical)
                        .focused($isEditing)
                        .disabled(draft.isRecording)
                        .lineLimit(2 ... 5)
                        .padding(KitMetrics.rowInset)
                        .accessibilityIdentifier("ask.draft")
                    DraftDictation(
                        store: store,
                        draft: draft,
                        canListen: canListen,
                        allowed: { store.canAsk },
                        resignFocus: { isEditing = false }
                    )
                    .accessibilityIdentifier("ask.dictate")
                }
                if let problem = draft.problem {
                    KitFooter(text: problem)
                }
                if !draft.isRecording, !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    preview
                }
            }
        }
        .onAppear { isEditing = true }
        .onDisappear { draft.cancel() }
        .onChange(of: canListen) { _, ready in
            if !ready { draft.cancel() }
        }
        .onChange(of: store.askContext) { _, _ in
            draft.cancel()
            draft.text = ""
        }
    }

    @ViewBuilder private var preview: some View {
        let request = draft.text
        switch Result(catching: { () throws(AskPlan.Problem) in try AskPlan(request) }) {
        case let .success(plan):
            KitSection(header: "Review") {
                ForEach(plan.steps.indices, id: \.self) { index in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "\(index + 1).circle.fill", tint: .purple),
                        verbatimTitle: plan.steps[index].value,
                        trailing: { EmptyView() }
                    )
                }
                KitRow(
                    title: "Find This on the Screen",
                    action: { start(request) },
                    trailing: { KitChevron() }
                )
                .disabled(!store.canAsk)
                .accessibilityIdentifier("ask.start")
            }
        case let .failure(problem):
            KitFooter(text: problem.message)
        }
    }
}

struct DraftDictation: View {
    let store: WorkspaceStore
    let draft: AskDraft
    let canListen: Bool
    let allowed: @MainActor @Sendable () -> Bool
    let resignFocus: () -> Void

    var body: some View {
        let active = draft.isRecording
        return KitRow(
            glyph: KitRowGlyph(systemImage: active ? "stop.fill" : "mic.fill", tint: .blue),
            title: active ? "Stop Dictation" : "Start Dictation",
            verbatimSubtitle: draft.partial.isEmpty ? nil : draft.partial,
            action: {
                if active {
                    Task { await draft.stop() }
                } else {
                    resignFocus()
                    let context = store.askContext
                    draft.start(with: store.dictationBackend, locale: store.dictationLocale) { [weak store = store] in
                        guard let store else { return false }
                        return allowed() && store.isSceneActive && store.askContext == context
                            && !store.isDictationInUse && !store.isMicrophoneRunning
                    }
                }
            },
            trailing: { if active { Image(systemName: "waveform") } }
        )
        .disabled(!canListen)
    }
}
