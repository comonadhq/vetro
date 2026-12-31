import CoreProtocol
import Foundation
import Observation

@MainActor
@Observable
final class ClientVoiceRemote {
    enum Phase: Equatable {
        case idle
        case listening
        case pausedForApproval
    }

    private static let answerByHand: LocalizedStringResource =
        "Answer the card by hand first. Your voice can’t approve."

    private static let pauseAfterAHalt = Duration.seconds(1)

    private(set) var phase = Phase.idle
    private(set) var notice: LocalizedStringResource?
    private(set) var lastTranscript = ""
    let draft = AskDraft()
    private var generation: UInt64 = 0

    var isActive: Bool {
        phase == .listening && draft.isRecording
    }

    func canRun(on store: WorkspaceStore) -> Bool {
        store.connectionState.isConnected
            && store.canAsk
            && store.isActiveOrAsking
            && !store.faceIDLockController.shouldBlockVideoFrames
            && !store.isApprovalPromptOpen
            && !store.isApprovalPanelOpen
            && store.approvalCard?.phase != .asking
            && !store.macUnlockState.isInProgress
            && !store.isDictationInUse
            && !store.isMicrophoneRunning
    }

    private struct ListenScope {
        let generation: UInt64
        let context: AskContext
        let targetBundle: FrontmostAppBundleID?
        let guidance: Bool
        let dispatch: @MainActor (String, Bool) -> Void
    }

    func startListening(
        on store: WorkspaceStore,
        guidance: Bool = false,
        backend: (any OnDeviceDictationBackend)? = nil,
        dispatch: (@MainActor (String, Bool) -> Void)? = nil
    ) {
        guard canRun(on: store), !isActive else { return }
        generation &+= 1
        let scope = ListenScope(
            generation: generation,
            context: store.askContext,
            targetBundle: store.frontmostAppBundleID,
            guidance: guidance,
            dispatch: dispatch ?? { words, isGuidance in store.startAsk(words, guidance: isGuidance) }
        )
        notice = nil
        store.dismissDictationDownload()
        draft.clear()
        phase = .listening
        draft.start(
            with: AskingDictationInput(store: store, backend: backend ?? store.dictationBackend),
            locale: store.dictationLocale,
            rules: .phone(store.productivityConfig.voiceClock),
            completed: { [weak self, weak store] in
                guard let self, let store, self.generation == scope.generation else { return }
                let spoken = self.draft.text
                self.draft.clear()
                self.phase = .idle
                self.dispatchIfUnchanged(spoken, scope: scope, on: store)
            },
            ended: { [weak self] problem in
                guard let self, self.generation == scope.generation else { return }
                if self.phase == .listening { self.phase = .idle }
                if let problem { self.notice = problem }
            },
            transcript: { [weak self, weak store] words, final in
                guard let self, let store, self.generation == scope.generation else { return "" }
                if final { self.listenForAHalt(in: self.draft.text + " " + words, scope: scope, on: store) }
                return self.phase == .listening ? words : ""
            },
            while: { [weak self, weak store] in
                guard let self, let store, self.generation == scope.generation, self.phase == .listening else {
                    return false
                }
                return self.canRun(on: store)
                    && store.askContext == scope.context
                    && store.frontmostAppBundleID == scope.targetBundle
            }
        )
    }

    private func listenForAHalt(in spoken: String, scope: ListenScope, on store: WorkspaceStore) {
        if store.hasOpenAskWork, Self.isHaltPhrase(spoken) {
            draft.cancel()
            phase = .idle
            Task { [weak self, weak store] in
                guard let self, let store, self.generation == scope.generation else { return }
                await self.handleTranscript(spoken, on: store)
            }
        } else if Self.isOnlyHalt(spoken) {
            Task { [weak self, weak store] in
                try? await Task.sleep(for: Self.pauseAfterAHalt)
                guard let self, let store, self.generation == scope.generation, self.phase == .listening,
                      self.draft.partial.isEmpty, Self.isOnlyHalt(self.draft.text) else { return }
                await self.handleTranscript(self.draft.text, on: store)
            }
        }
    }

    private func dispatchIfUnchanged(_ spoken: String, scope: ListenScope, on store: WorkspaceStore) {
        guard store.askContext == scope.context, store.frontmostAppBundleID == scope.targetBundle else {
            notice = "The front app changed on the Mac. Voice request cancelled."
            return
        }
        Task { @MainActor [weak self, weak store] in
            guard let self, let store, self.generation == scope.generation else { return }
            guard store.askContext == scope.context, store.frontmostAppBundleID == scope.targetBundle else {
                self.notice = "The front app changed on the Mac. Voice request cancelled."
                return
            }
            await self.handleTranscript(spoken, on: store, guidance: scope.guidance, dispatch: scope.dispatch)
        }
    }

    func finishListening() async {
        guard draft.isRecording else {
            cancelListening()
            return
        }
        await draft.stop()
        if !draft.isRecording, phase == .listening {
            phase = .idle
            if let problem = draft.problem { notice = problem }
        }
    }

    func cancelListening() {
        generation &+= 1
        draft.clear()
        if phase == .listening {
            phase = .idle
        }
    }

    func pauseForApproval() {
        generation &+= 1
        draft.clear()
        phase = .pausedForApproval
        notice = Self.answerByHand
    }

    func approvalEnded() {
        guard phase == .pausedForApproval else { return }
        phase = .idle
        notice = nil
    }

    func stopForBoundary(notice message: LocalizedStringResource? = nil) {
        generation &+= 1
        draft.clear()
        lastTranscript = ""
        phase = .idle
        notice = message
    }

    func handleTranscript(
        _ raw: String,
        on store: WorkspaceStore,
        guidance: Bool = false,
        dispatch: (@MainActor (String, Bool) -> Void)? = nil
    ) async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if phase == .listening { phase = .idle }
            return
        }
        guard store.connectionState.isConnected,
              !store.faceIDLockController.shouldBlockVideoFrames,
              store.isSceneActive,
              store.canAsk else {
            stopForBoundary(notice: "Voice remote stopped because this session cannot accept Ask requests.")
            return
        }
        if store.hasOpenAskWork ? Self.isHaltPhrase(trimmed) : Self.isOnlyHalt(trimmed) {
            generation &+= 1
            draft.clear()
            phase = .idle
            notice = store.hasOpenAskWork
                ? "Stopped. Say it again if you meant a control in the app." : "Stopped listening."
            await store.stopAsk()
            return
        }
        if store.isApprovalPanelOpen || store.isApprovalPromptOpen || store.approvalCard?.phase == .asking {
            generation &+= 1
            draft.clear()
            phase = .pausedForApproval
            notice = Self.isConsentPhrase(trimmed) ? "Almost. Vetro needs your hand for this." : Self.answerByHand
            return
        }
        if Self.isConsentPhrase(trimmed) {
            phase = .idle
            notice = "There is nothing to approve now. Say what to do on this Mac."
            return
        }
        do {
            let plan = try AskPlan(trimmed)
            guard !guidance || (store.supportsGuidance && plan.steps.count == 1) else {
                phase = .idle
                notice = "Ask for one control at a time in Show Me."
                return
            }
            lastTranscript = trimmed
            phase = .idle
            notice = nil
            let runDispatch = dispatch ?? { words, isGuidance in store.startAsk(words, guidance: isGuidance) }
            runDispatch(trimmed, guidance)
        } catch {
            phase = .idle
            notice = error.message
        }
    }

    static func isConsentPhrase(_ phrase: String) -> Bool {
        let words = normalizedWords(phrase)
        guard !words.isEmpty else { return false }
        let single: Set = [
            "yes", "yeah", "yep", "sure", "ok", "okay", "approve", "approved",
            "confirm", "confirmed", "agreed", "accept", "allow"
        ]
        let multi: Set = [
            "do it", "go ahead", "go for it", "approve step", "approve it",
            "approve plan", "yes please", "allow it", "confirm it"
        ]
        return (words.count == 1 && single.contains(words[0])) || multi.contains(words.joined(separator: " "))
    }

    private static func normalizedWords(_ phrase: String) -> [String] {
        phrase.lowercased().split { !$0.isLetter }.map(String.init)
    }
}
