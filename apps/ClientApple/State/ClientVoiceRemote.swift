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
        draft.clear()
        phase = .listening
        draft.start(
            with: AskingDictationInput(store: store, backend: backend ?? store.dictationBackend),
            locale: store.dictationLocale,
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
                if final, Self.isHaltPhrase(words) {
                    self.draft.cancel()
                    self.phase = .idle
                    Task { @MainActor [weak self, weak store] in
                        guard let self, let store, self.generation == scope.generation else { return }
                        await self.handleTranscript(
                            words, on: store, guidance: scope.guidance, dispatch: scope.dispatch
                        )
                    }
                    return ""
                }
                return words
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
        if Self.isHaltPhrase(trimmed) {
            generation &+= 1
            draft.clear()
            phase = .idle
            notice = "Stopped."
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

extension ClientVoiceRemote {
    static func isHaltPhrase(_ phrase: String) -> Bool {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isDictationEntry(trimmed) else { return false }
        let folded = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty else { return false }
        let polite: Set = ["please", "could", "can", "would", "you", "bitte"]
        let remaining = words.drop { polite.contains($0) }
        guard let first = remaining.first else { return false }
        if remaining.prefix(2).joined(separator: " ") == "never mind" { return true }
        let leadingHalts: Set = [
            "stop", "halt", "pause", "end", "cancel", "abort", "stopp", "stoppe",
            "beende", "pausiere", "halte", "deten", "detente", "para", "pausa", "termina",
            "arrete", "interromps", "ferma", "fermati", "interrompi", "basta", "pare", "encerre"
        ]
        if leadingHalts.contains(first) { return true }
        let unspaced = ["停止", "止めて", "ストップ", "중지", "정지", "暂停", "暫停"]
        let compact = words.joined()
        return unspaced.contains { compact.contains($0) }
    }

    private static func isDictationEntry(_ trimmed: String) -> Bool {
        if hasQuotedDictation(trimmed) { return true }
        let said = trimmed.replacing(/^(?:(?:please|could you|can you|would you)[, ]+)+/.ignoresCase(), with: "")
        if said.wholeMatch(of: /dictate “([^”]+)”/.ignoresCase()) != nil { return true }
        let quoteOpens: Set<Character> = ["“", "„", "«", "「", "『", "\""]
        guard !said.contains(where: quoteOpens.contains) else { return false }
        if hasFieldFirstDictation(said) { return true }
        if let match = said.prefixMatch(of: /(\p{L}+)[ ]+/) {
            let verb = String(match.1).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            let always: Set = ["type", "dictate", "tippe", "escribe", "ecris", "scrivi", "escreva", "digite", "digita"]
            let withPlace: Set = [
                "write",
                "right",
                "enter",
                "insert",
                "put",
                "add",
                "schreibe",
                "gib",
                "introduce",
                "saisis",
                "inserisci"
            ]
            let body = String(said[match.range.upperBound...]).trimmingCharacters(in: .whitespaces)
            let connector = /[ ]+(?:in ?to|in|to|on|under|en|dans|nel|nella|em|na|im|ins|and (?:to|2|two))[ ]+/
            if !body.isEmpty,
               always.contains(verb) || (withPlace.contains(verb) && body.contains(connector.ignoresCase())) {
                return true
            }
        }
        return said.wholeMatch(of: /.+?に.+?(?:と|を)(?:入力|書いて|記入).*/) != nil
            || said.wholeMatch(of: /(?:请)?在.+?(?:中|里面|里)?(?:输入|填写|写入|輸入|填寫).+/) != nil
            || said.wholeMatch(of: /.+?에 .+?(?:이라고|라고|을|를)? ?(?:입력|써|적어).*/) != nil
    }

    private static func hasQuotedDictation(_ request: String) -> Bool {
        let pairs: [(Character, Character)] = [
            ("“", "”"), ("„", "“"), ("«", "»"), ("「", "」"), ("『", "』"), ("\"", "\"")
        ]
        guard let start = request.firstIndex(where: { letter in pairs.contains { $0.0 == letter } }),
              let close = pairs.first(where: { $0.0 == request[start] })?.1,
              let end = request.lastIndex(of: close), request.index(after: start) < end else { return false }
        let rest = String(request[..<start]) + " " + String(request[request.index(after: end)...])
        let folded = rest.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let spaced = " " + folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        let spacedTyping = [
            "type", "write", "enter", "fill", "schreibe", "schreib", "gib", "trage", "eingeben",
            "escribe", "introduce", "pon", "ecris", "saisis", "tape", "scrivi", "inserisci",
            "digita", "escreva", "digite"
        ]
        let unspacedTyping = ["入力", "입력", "输入", "填写"]
        return spacedTyping.contains { spaced.contains(" \($0) ") }
            || unspacedTyping.contains { folded.contains($0) }
            || folded.contains(/^\s*(?:(?:please|could you|can you|would you)[, ]+)?put +in(?:to)? +\S/)
    }

    private static func hasFieldFirstDictation(_ said: String) -> Bool {
        let into = /(?:in|into|under) (?:the )?.+?,? (?:type|write|enter|put|add) (.+)/
        let within = /(?:fill(?: in)?|feel) (?:(?:the|that) )?.+? with(in .+)/
        let fill = /(?:fill(?: in)?|feel|set) (?:(?:the|that) )?.+? (?:with|to) (.+)/
        let matched = said.wholeMatch(of: into.ignoresCase()).map { String($0.1) }
            ?? said.wholeMatch(of: within.ignoresCase()).map { String($0.1) }
            ?? said.wholeMatch(of: fill.ignoresCase()).map { String($0.1) }
        guard let body = matched else { return false }
        let folded = body.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded.wholeMatch(of: /(?:(?:some|my|the|a) )?(?:text|words|something|draft|message)/) == nil
    }
}
