import CoreProtocol
import SwiftUI

struct AskComposer: View {
    let store: WorkspaceStore
    let onBack: () -> Void
    let start: @MainActor (String, Bool) -> Void
    var targetApp: String?
    var initialRequest = ""
    @State private var guidance = false

    @State private var draft = AskDraft()
    @State private var didLoadDraft = false
    @FocusState private var isEditing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private var canListen: Bool {
        store.canAsk && store.isActiveOrAsking && !store.isDictationInUse && !store.isMicrophoneRunning
    }

    private var plan: AskPlan? {
        guard !draft.isRecording, store.canAsk, let plan = try? AskPlan(draft.text),
              !guidance || (store.supportsGuidance && plan.steps.count == 1) else { return nil }
        return plan
    }

    var body: some View {
        KitSheet(title: "Ask Vetro", onBack: onBack, onClose: store.closeMenuSearch) {
            KitScrollPage {
                VStack(alignment: .leading, spacing: 14) {
                    target
                    if store.supportsGuidance { modes }
                    field
                }
                if draft.failure == .permissionDenied {
                    RefusedMicrophoneCard()
                } else if let problem = draft.problem {
                    KitFooter(text: problem)
                }
                if let remoteNotice = store.voiceRemote.notice { KitFooter(text: remoteNotice) }
                if !draft.isRecording, !store.voiceRemote.isActive {
                    if draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if store.supportsGuidance { suggestions }
                    } else {
                        preview
                    }
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if plan != nil, !store.voiceRemote.isActive {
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
            draft.text = initialRequest
            isEditing = initialRequest.isEmpty
        }
        .onDisappear {
            draft.cancel()
            store.voiceRemote.cancelListening()
        }
        .onChange(of: canListen) { _, ready in
            if !ready {
                draft.cancel()
                store.voiceRemote.cancelListening()
            }
        }
        .onChange(of: store.askContext) {
            draft.clear()
            store.voiceRemote.cancelListening()
        }
        .onChange(of: store.frontmostAppBundleID) {
            draft.clear()
            store.voiceRemote.cancelListening()
        }
        .onChange(of: store.supportsGuidance) { _, supported in
            if guidance, !supported {
                draft.clear()
                store.voiceRemote.cancelListening()
            }
        }
        .onChange(of: guidance) {
            store.voiceRemote.cancelListening()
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
        guard !store.hidesWindowNames, !store.faceIDLockController.shouldBlockVideoFrames, store.canAsk,
              let bundle = store.frontmostAppBundleID?.value else { return nil }
        let key = store.activeConnectedHostPublicKeyHex
        let recent = key.flatMap { store.firstScreen.windows[$0] }
        let name = targetApp ?? recent?.all.first { $0.bundleID == bundle }?.appName
            ?? store.shownWindows.first { $0.window.bundleID == bundle }?.window.applicationName
        return name.map { store.artwork(name: $0, bundle: bundle) }
    }

    @ViewBuilder private var modes: some View {
        let mode = Picker("Request type", selection: $guidance) {
            Label("Review & Act", systemImage: "checkmark.shield").tag(false)
            Label("Show Me", systemImage: "scope").tag(true)
        }
        .disabled(store.voiceRemote.phase == .listening)
        .accessibilityIdentifier("ask.mode")
        if textSize.isAccessibilitySize {
            mode.pickerStyle(.menu)
        } else {
            mode.pickerStyle(.segmented)
        }
    }

    private var field: some View {
        KitSection(
            footer: guidance
                ? "Highlight one control without using it."
                : "Separate steps with “then”. You review each action before it runs."
        ) {
            TextField(
                guidance ? "Which control should Vetro highlight?" : "What should the Mac do?",
                text: $draft.text,
                axis: .vertical
            )
            .focused($isEditing)
            .disabled(draft.isRecording)
            .lineLimit(2 ... 5)
            .padding(KitMetrics.rowInset)
            .accessibilityIdentifier("ask.draft")
            DraftDictation(
                store: store,
                draft: draft,
                canListen: canListen && !store.voiceRemote.isActive,
                allowed: { store.canAsk },
                resignFocus: { isEditing = false }
            )
            .accessibilityIdentifier("ask.dictate")
            VoiceRemoteRow(
                store: store,
                guidance: guidance,
                canStart: canListen && !draft.isRecording,
                resignFocus: { isEditing = false },
                start: start
            )
            .accessibilityIdentifier("ask.voiceRemote")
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
            KitFooter(text: "Ask for one control at a time in Show Me.")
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

    private var title: LocalizedStringResource {
        switch draft.phase {
        case .idle: "Start Dictation"
        case .preparing: "Cancel Dictation"
        case .listening: "Stop Dictation"
        case .finishing: "Finishing dictation…"
        }
    }

    var body: some View {
        let active = draft.isRecording
        return KitRow(
            glyph: KitRowGlyph(systemImage: active ? "stop.fill" : "mic.fill", tint: .blue),
            title: title,
            verbatimSubtitle: draft.partial.isEmpty ? nil : draft.partial,
            action: {
                if active {
                    Task { await draft.stop() }
                } else {
                    resignFocus()
                    let context = store.askContext
                    let input = AskingDictationInput(store: store, backend: store.dictationBackend)
                    draft.start(
                        with: input, locale: store.dictationLocale, rules: .phone(store.productivityConfig.voiceClock)
                    ) { [weak store = store] in
                        guard let store else { return false }
                        return allowed() && store.isActiveOrAsking && store.askContext == context
                            && !store.isDictationInUse && !store.isMicrophoneRunning
                    }
                }
            },
            trailing: {
                if draft.phase == .preparing || draft.phase == .finishing {
                    ProgressView()
                } else if active {
                    Image(systemName: "waveform")
                }
            }
        )
        .disabled(!canListen || draft.phase == .finishing)
    }
}

private struct VoiceRemoteRow: View {
    let store: WorkspaceStore
    let guidance: Bool
    let canStart: Bool
    let resignFocus: () -> Void
    let start: @MainActor (String, Bool) -> Void

    private var remote: ClientVoiceRemote { store.voiceRemote }

    private var title: LocalizedStringResource {
        if remote.draft.phase == .finishing { return "Sending Voice Request…" }
        if remote.isActive { return "Send Voice Request" }
        return "Voice Remote"
    }

    var body: some View {
        let active = remote.isActive
        return KitRow(
            glyph: KitRowGlyph(systemImage: active ? "waveform.circle.fill" : "mic.badge.plus", tint: .purple),
            title: title,
            verbatimSubtitle: remote.draft.partial.isEmpty ? nil : remote.draft.partial,
            action: {
                if active {
                    Task { await remote.finishListening() }
                } else {
                    resignFocus()
                    remote.startListening(on: store, guidance: guidance, dispatch: start)
                }
            },
            trailing: {
                if remote.draft.phase == .preparing || remote.draft.phase == .finishing {
                    ProgressView()
                } else if active {
                    Image(systemName: "waveform")
                }
            }
        )
        .disabled((!active && (!canStart || !remote.canRun(on: store))) || remote.draft.phase == .finishing)
    }
}
