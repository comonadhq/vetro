import CoreProtocol
import SwiftUI

struct AskComposer: View {
    let store: WorkspaceStore
    let onBack: () -> Void
    let start: @MainActor (String, Bool) -> Void
    var targetApp: String?
    var initialRequest = ""
    @State private var guidance = false

    @State private var didLoadDraft = false
    @FocusState private var isEditing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private var voice: ClientVoiceRemote { store.voiceRemote }
    private var draft: AskDraft { voice.draft }

    private var canListen: Bool {
        voice.canRun(on: store)
    }

    private var plan: AskPlan? {
        guard !draft.isRecording, store.canAsk, let plan = try? AskPlan(draft.text),
              !guidance || (store.supportsGuidance && plan.steps.count == 1) else { return nil }
        return plan
    }

    var body: some View {
        KitSheet(title: "Ask Vetro", isBeta: true, onBack: onBack, onClose: store.closeMenuSearch) {
            KitScrollPage {
                VStack(alignment: .leading, spacing: 14) {
                    target
                    if store.supportsGuidance { modes }
                    field
                }
                VoiceHelp(store: store, draft: draft, notice: voice.notice)
                if store.askAccess == .closed { block }
                if !draft.isRecording {
                    if draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if store.supportsGuidance, !canOnlyType { suggestions }
                    } else {
                        preview
                    }
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if plan != nil {
                    KitPrimaryButton(
                        title: guidance ? "Show Me" : "Find This on the Screen",
                        systemImage: guidance ? "scope" : "sparkle.magnifyingglass"
                    ) {
                        guard plan != nil else { return }
                        start(draft.text, guidance)
                    }
                    .frame(maxWidth: KitMetrics.sheetWidth)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("ask.start")
                }
            }
        }
        .onAppear {
            guard !didLoadDraft else { return }
            didLoadDraft = true
            voice.open(with: initialRequest)
            isEditing = initialRequest.isEmpty && store.screenState.hasHardwareKeyboard
        }
        .onDisappear { voice.cancelListening() }
        .onChange(of: canListen) { _, ready in
            if !ready { voice.closeMicrophone() }
        }
        .onChange(of: store.askContext) { voice.contextChanged(from: $0, to: $1) }
        .onChange(of: store.frontmostAppBundleID) { voice.frontAppChanged(to: app?.name) }
        .onChange(of: store.supportsGuidance) { _, supported in
            if !supported { guidance = false }
        }
        .onChange(of: guidance) { voice.closeMicrophone() }
    }

    @ViewBuilder private var block: some View {
        if let reason = store.inputBlockReason {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: reason.systemImage, tint: .caution),
                    title: reason.title,
                    subtitle: store.nextStep(for: reason),
                    trailing: { EmptyView() }
                )
            }
        } else {
            KitFooter(text: store.askOffLine ?? "\(store.macDisplayName) takes no requests now.")
        }
    }

    private var target: some View {
        HStack(spacing: 12) {
            if let app, !store.hidesWindowNames {
                MacAppTile(artwork: app, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: app.name).font(.headline)
                    Text(verbatim: store.macDisplayName).font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                store.connectedMacGlyph.tile(size: 40)
                Text(verbatim: store.macDisplayName).font(.headline)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .padding(.horizontal, 4)
    }

    private var app: MacAppArtwork? {
        guard !store.hidesWindowNames, !store.faceIDLockController.shouldBlockVideoFrames,
              store.askAccess != .closed, let bundle = store.frontmostAppBundleID?.value else { return nil }
        return (targetApp ?? store.nameOfTheFrontApp).map { store.artwork(name: $0, bundle: bundle) }
    }

    @ViewBuilder private var modes: some View {
        let mode = Picker("Request type", selection: $guidance) {
            Label("Review & Act", systemImage: "checkmark.shield").tag(false)
            Label("Show Me", systemImage: "scope").tag(true)
        }
        .disabled(draft.isRecording)
        .accessibilityIdentifier("ask.mode")
        if textSize.isAccessibilitySize {
            Menu {
                mode.pickerStyle(.inline)
            } label: {
                HStack(spacing: 12) {
                    Text(guidance ? "Show Me" : "Review & Act")
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .padding(.horizontal, KitMetrics.rowInset)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .disabled(draft.isRecording)
        } else {
            mode.pickerStyle(.segmented)
        }
    }

    private var canOnlyType: Bool {
        let ownLanguage = draft.missingLanguage ?? store.dictationLocale.identifier(.bcp47)
        switch VoiceFile(missing: draft.missingLanguage, download: store.productivity.dictationDownload) {
        case .missing: return true
        case let .loading(name, _), let .failed(name): return name == ownLanguage
        case .ready, nil: return draft.failure == .permissionDenied
        }
    }

    private var hint: LocalizedStringResource {
        if draft.phase == .finishing {
            return "One moment…"
        }
        if draft.isRecording {
            return voice.isHeld ? "Lift your finger to send." : "Tap the button again when you are done."
        }
        if guidance {
            return "Highlight one control without using it."
        }
        if canOnlyType || !canListen || draft.failure == .unsupportedLocale {
            return "You can type your request here."
        }
        return draft.text.isEmpty
            ? "Tap the microphone and speak. Or hold it, speak and lift your finger to send."
            : "Separate steps with “then”. You review each action before it runs."
    }

    private var betaLine: LocalizedStringResource? {
        store.hasOpenAskWork
            ? nil : "Ask is in beta. It can choose the wrong control, so look at each step."
    }

    private var field: some View {
        KitSection(note: betaLine, footer: hint) {
            SpokenField(
                draft: draft,
                prompt: guidance ? "Which control should Vetro highlight?" : "What should the Mac do?",
                spokenPrompt: guidance ? "Which control should Vetro highlight?" : "Say what to do on this Mac.",
                identifier: "ask.draft",
                canListen: canListen,
                isEditing: $isEditing
            ) { touch in
                voice.touch(touch, on: store, guidance: guidance, dispatch: start)
            }
        }
    }

    private var suggestions: some View {
        KitSection(header: "Try Show Me") {
            example("Search", icon: "magnifyingglass")
            example("Share", icon: "square.and.arrow.up")
        }
    }

    private func example(_ title: LocalizedStringResource, icon: String) -> some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: icon, tint: .indigo),
            title: title,
            action: {
                guidance = true
                draft.text = String(localized: title)
                isEditing = true
            },
            trailing: { Image(systemName: "arrow.up.left").foregroundStyle(.secondary) }
        )
    }

    @ViewBuilder private var preview: some View {
        let request = draft.text
        switch Result(catching: { () throws(AskPlan.Problem) in try AskPlan(request) }) {
        case let .success(plan) where guidance && plan.steps.count != 1:
            problemLine("Ask for one control at a time in Show Me.")
        case let .success(plan):
            KitSection(header: "Review") {
                ForEach(plan.steps.indices, id: \.self) { index in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "\(index + 1).circle.fill", tint: .purple),
                        verbatimTitle: plan.steps[index].value,
                        trailing: { EmptyView() }
                    )
                }
            }
        case let .failure(problem):
            problemLine(problem.message)
        }
    }

    private func problemLine(_ text: LocalizedStringResource) -> some View {
        KitFooter(text: text).kitAnnouncing(text, isInitial: true)
    }
}
