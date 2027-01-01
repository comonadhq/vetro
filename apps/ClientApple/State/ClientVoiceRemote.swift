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
    private var hold = MicrophoneHold()
    private var generation: UInt64 = 0

    var isHeld: Bool {
        hold.isHeld
    }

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

    func open(with request: String) {
        cancelListening()
        draft.text = request
        notice = nil
    }

    func touch(
        _ touch: MicrophoneTouch,
        on store: WorkspaceStore,
        guidance: Bool = false,
        backend: (any OnDeviceDictationBackend)? = nil,
        dispatch: (@MainActor (String, Bool) -> Void)? = nil
    ) {
        switch hold.take(touch, phase: draft.phase, isAsking: store.isAskingForMicrophone) {
        case .start:
            startListening(on: store, guidance: guidance, isHeld: hold.isHeld, backend: backend, dispatch: dispatch)
        case .finish:
            Task { await finishListening() }
        case .giveUp:
            closeMicrophone(saying: "Hold the microphone while you speak.")
        case .goOn:
            break
        }
    }

    func frontAppChanged(to name: String?) {
        let wasOpen = phase == .listening
        closeMicrophone()
        guard wasOpen || !draft.text.allSatisfy(\.isWhitespace) else { return }
        notice = name.map { "\($0) is in front now. Check your request." }
            ?? "Another app is in front now. Check your request."
    }

    func contextChanged(from old: AskContext, to next: AskContext) {
        guard old.isSameVisit(as: next) else {
            forget()
            return
        }
        closeMicrophone(saying: Self.reason(from: old, to: next))
    }

    private static func reason(from old: AskContext, to next: AskContext) -> LocalizedStringResource? {
        old.revision != next.revision && old.blocks == next.blocks ? "The Mac display changed. Tap to go on." : nil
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
        isHeld: Bool = true,
        backend: (any OnDeviceDictationBackend)? = nil,
        dispatch: (@MainActor (String, Bool) -> Void)? = nil
    ) {
        guard canRun(on: store), !isActive else { return }
        hold.isHeld = isHeld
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
        phase = .listening
        let before = draft.text
        draft.start(
            with: AskingDictationInput(store: store, backend: backend ?? store.dictationBackend),
            locale: store.dictationLocale,
            rules: .phone(store.productivityConfig.voiceClock),
            completed: { [weak self, weak store] in
                guard let self, let store, self.generation == scope.generation else { return }
                self.phase = .idle
                defer { self.hold.isHeld = false }
                guard self.draft.text != before else {
                    self.notice = DictationCancellationReason.heardNothing.sentence
                    return
                }
                if self.hold.isHeld || self.isHalt(self.draft.text, on: store) {
                    self.dispatchIfUnchanged(self.draft.text, scope: scope, on: store)
                }
            },
            ended: { [weak self, weak store] _ in
                guard let self, self.generation == scope.generation else { return }
                self.hold.isHeld = false
                guard self.phase == .listening else { return }
                self.phase = .idle
                if let store { self.notice = Self.reason(from: scope.context, to: store.askContext) }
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

    private func isHalt(_ words: String, on store: WorkspaceStore) -> Bool {
        store.hasOpenAskWork ? Self.isHaltPhrase(words) : Self.isOnlyHalt(words)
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
        Task { [weak self, weak store] in
            guard let self, let store, self.generation == scope.generation else { return }
            guard store.askContext == scope.context, store.frontmostAppBundleID == scope.targetBundle else {
                self.frontAppChanged(to: store.nameOfTheFrontApp)
                return
            }
            await self.handleTranscript(spoken, on: store, guidance: scope.guidance, dispatch: scope.dispatch)
        }
    }

    func finishListening() async {
        guard draft.isRecording else {
            closeMicrophone()
            return
        }
        await draft.stop()
        if !draft.isRecording, phase == .listening {
            phase = .idle
        }
    }

    func cancelListening() {
        closeMicrophone()
        draft.clear()
    }

    func closeMicrophone(saying reason: LocalizedStringResource? = nil) {
        guard phase == .listening else { return }
        generation &+= 1
        let ownReason = draft.lastWordsReason?.sentence
        draft.close()
        hold.isHeld = false
        phase = .idle
        notice = ownReason ?? reason
    }

    func pauseForApproval() {
        closeMicrophone()
        phase = .pausedForApproval
        notice = Self.answerByHand
    }

    func approvalEnded() {
        guard phase == .pausedForApproval else { return }
        phase = .idle
        notice = nil
    }

    func forget() {
        generation &+= 1
        draft.clear()
        hold.isHeld = false
        lastTranscript = ""
        phase = .idle
        notice = nil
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
            closeMicrophone()
            notice = store.askOffLine ?? "\(store.macDisplayName) takes no requests now."
            return
        }
        if isHalt(trimmed, on: store) {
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
            draft.close()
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
                notice = nil
                return
            }
            lastTranscript = trimmed
            phase = .idle
            notice = nil
            let runDispatch = dispatch ?? { words, isGuidance in store.startAsk(words, guidance: isGuidance) }
            runDispatch(trimmed, guidance)
        } catch {
            phase = .idle
            notice = nil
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
