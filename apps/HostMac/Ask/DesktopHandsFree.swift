import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation
import VetroLocalModel

extension DesktopAsk {
    var stage: DesktopTalk.Stage {
        if readingAnswer { return .speaking }
        if phase == .looking { return .thinking }
        if phase == .acting { return .acting }
        if talk.ear.phase == .finishing { return .thinking }
        if !(talk.ear.text + talk.ear.partial).isEmpty { return .hearing }
        if awaitsApproval { return .review }
        guard talk.isOn else { return .off }
        return talk.ear.phase == .listening ? .listening : .starting
    }

    func toggleTalk(on mac: HostSessionController) {
        if talk.isOn { endTalk() } else { beginTalk(on: mac) }
    }

    func beginTalk(
        on mac: HostSessionController,
        using input: (@MainActor (MacAudioInput) -> any DictationInput)? = nil
    ) {
        guard !talk.isOn, !draft.isRecording, mac.ask.isOn, mac.activeSessionID == nil,
              mac.currentInputBlock == nil, !mac.ask.services.link.isPending else { return }
        (talk.isOn, talk.notice, talk.lastHeard) = (true, nil, .now)
        stopSpeaking()
        commands.clear()
        talk.loop = Task { [weak self, weak mac] in
            repeat {
                guard let self, let mac, self.talk.isOn else { return }
                await self.tendTalk(on: mac, using: input)
            } while await (try? Task.sleep(for: .milliseconds(60))) != nil
        }
    }

    func endTalk() {
        guard talk.isOn else { return }
        talk.halts += 1
        talk.isOn = false
        talk.loop?.cancel()
        talk.loop = nil
        talk.ear.clear()
        talk.suppressedEchoReply = nil
        talk.clearGrounding()
        audioInput?.clearSpeechSamples()
        audioInput = nil
    }

    func stopTalking() {
        endTalk()
        if isBusy || !remaining.isEmpty, filing?.stopAfterCurrentFile() != true { cancel() }
    }

    private func tendTalk(
        on mac: HostSessionController, using input: (@MainActor (MacAudioInput) -> any DictationInput)?
    ) async {
        guard mac.ask.isOn, mac.activeSessionID == nil, mac.currentInputBlock == nil else {
            endTalk()
            talk.forgetAll()
            return
        }
        if readingAnswer {
            talk.lastHeard = .now
            if speech?.isSpeaking == false { stopSpeaking() }
        }
        if talk.ear.problem != nil { return endTalkForProblem() }
        if isBusy { talk.lastHeard = max(talk.lastHeard, talk.changedAt) }
        guard talk.isOn, talk.lastHeard.duration(to: .now) < DesktopTalk.longestQuiet else { return endTalk() }
        if talk.heard.isEmpty, !isHearing, !readingAnswer { settle(on: mac) }
        let isTyping = phase == .idle && !words.isEmpty
        if talk.ear.isRecording {
            if isTyping, talk.heard.isEmpty { return talk.ear.cancel() }
            await tendEar(on: mac)
        } else if replacement == nil, !mac.ask.services.link.isPending, !isTyping {
            await openEar(on: mac, using: input)
        }
    }

    private func endTalkForProblem() {
        let problem = talk.ear.problem
        endTalk()
        talk.notice = problem.map { .missed(String(localized: $0)) }
    }

    var isListening: Bool { talk.isOn || draft.isRecording || commands.isRecording }
    var isHearing: Bool {
        talk.waiting > 0 || talk.isOn && !Self.withoutFillers(talk.ear.text + " " + talk.ear.partial).isEmpty
    }

    private func goOn(on mac: HostSessionController) { Task { await next(on: mac) } }

    private func settle(on mac: HostSessionController) {
        if case .window(_, true) = phase, !remaining.isEmpty { return goOn(on: mac) }
        if awaitsApproval, isKnownStep, runsUnasked(on: mac) {
            Task { await proceed(on: mac) }
            return
        }
        guard case let .ended(end) = phase else { return }
        let went = end == .done || end == .alreadySet
        if went, !remaining.isEmpty {
            if feedback != .unchanged, feedback != .browser { goOn(on: mac) }
        } else if went {
            rest()
        } else if !canEdit {
            let notice = talk.notice ?? .missed(end.desktopMessage)
            rest()
            talk.notice = notice
        }
    }

    private func rest() {
        let (notice, choices) = (talk.notice, talk.pendingFileChoices)
        let complete = talk.pendingFileChoicesComplete
        reset()
        (talk.notice, talk.pendingFileChoices) = (notice, choices)
        talk.pendingFileChoicesComplete = complete
    }

    private func openEar(
        on mac: HostSessionController, using input: (@MainActor (MacAudioInput) -> any DictationInput)?
    ) async {
        guard let front = availableTarget(on: mac) else {
            talk.notice = .unavailable
            return
        }
        if talk.notice == .unavailable { talk.notice = nil }
        let options = mac.ask.services.preferences
        let names = options.hearNames ? await controlNames(in: front, on: mac) : []
        guard talk.isOn, !talk.ear.isRecording, availableTarget(on: mac) == front else { return }
        let audio = makeTalkAudioInput(front: front, names: names, on: mac)
        audioInput = audio
        talk.ear.text = ""
        talk.heard = ""
        talk.suppressedEchoReply = nil
        talk.ear.start(
            with: input?(audio) ?? options.speech.backend(audio),
            locale: options.locale,
            recoverAudio: true,
            completed: { [weak self, weak mac] in
                guard let self, let mac, self.talk.isOn else { return }
                let words = self.talk.ear.text
                let halts = self.talk.halts
                let speakerVerified = self.consumeSpokenVerification(on: mac, from: audio)
                self.talk.ear.text = ""
                self.talk.waiting += 1
                Task {
                    self.talk.waiting -= 1
                    guard self.talk.halts == halts else { return }
                    await self.take(utterance: words, on: mac, speakerVerified: speakerVerified)
                }
            },
            transcript: { [weak self, weak mac] words, isFinal in
                guard let self, let mac else { return words }
                return self.filterIncomingTranscript(words, isFinal: isFinal, on: mac)
            },
            while: { [weak self, weak mac] in
                guard let self, let mac, self.talk.isOn else { return false }
                return self.availableTarget(on: mac) == front
            }
        )
    }

    private func rememberSuppressedEcho() {
        guard let speech = talk.recentSpeech else { return }
        let expiresAt = (readingAnswer ? .now : speech.spokeAt) + SpeechEchoFilter.tailWindow
        if let existing = talk.suppressedEchoReply, existing.text == speech.text {
            talk.suppressedEchoReply = DesktopTalk.SuppressedEcho(
                text: speech.text, expiresAt: max(existing.expiresAt, expiresAt)
            )
        } else {
            talk.suppressedEchoReply = DesktopTalk.SuppressedEcho(text: speech.text, expiresAt: expiresAt)
        }
    }

    private func filterIncomingTranscript(
        _ words: String, isFinal: Bool, on mac: HostSessionController
    ) -> String {
        let cleaned = Self.withoutFillers(words)
        guard !cleaned.isEmpty, talk.recentSpeech != nil || talk.suppressedEchoReply != nil else { return words }
        switch echoDecision(for: cleaned, on: mac) {
        case .ignoreEcho:
            if isFinal, !readingAnswer { talk.suppressedEchoReply = nil } else { rememberSuppressedEcho() }
            talk.heard = ""
            return ""
        case .interruptStop where readingAnswer:
            stopEchoInterrupt()
            return ""
        case .passThrough where readingAnswer:
            talk.suppressedEchoReply = nil
            if cleaned.count >= 2 || isFinal { stopSpeaking() }
            return words
        case .interruptStop, .passThrough:
            talk.suppressedEchoReply = nil
            return words
        }
    }

    private func stopEchoInterrupt() {
        talk.suppressedEchoReply = nil
        stopSpeaking()
        talk.ear.cancel()
        talk.ear.text = ""
        talk.heard = ""
        if isBusy || !remaining.isEmpty, filing?.stopAfterCurrentFile() != true { cancel() }
    }

    private func controlNames(in front: FrontApp, on mac: HostSessionController) async -> [String] {
        guard case let .read(look) = await mac.accessibilityReader.readScreenCached(front) else { return [] }
        var seen: Set<String> = []
        let names = look.locatedControls.filter { !$0.isInWebPage && !$0.isMadeByPage }.map(\.name)
        return Array(names.filter { OfflineSpeech.canHint($0) && seen.insert($0).inserted }.prefix(40))
    }

    private func handleLiveEcho(_ spoken: String, on mac: HostSessionController) -> Bool {
        guard !spoken.isEmpty, talk.recentSpeech != nil || talk.suppressedEchoReply != nil else { return false }
        switch echoDecision(for: spoken, on: mac) {
        case .ignoreEcho:
            rememberSuppressedEcho()
            if !talk.ear.text.isEmpty { talk.ear.text = "" }
            if !readingAnswer, !talk.ear.partial.isEmpty { talk.ear.cancel() }
            talk.heard = ""
            return true
        case .interruptStop where readingAnswer:
            stopEchoInterrupt()
            return true
        case .passThrough where readingAnswer:
            talk.suppressedEchoReply = nil
            if spoken.count >= 2 || !talk.ear.text.isEmpty { stopSpeaking() }
            return false
        case .interruptStop, .passThrough:
            talk.suppressedEchoReply = nil
            return false
        }
    }

    private func handleUtteranceEcho(_ phrase: String, on mac: HostSessionController) -> Bool {
        guard talk.recentSpeech != nil || talk.suppressedEchoReply != nil else { return false }
        switch echoDecision(for: phrase, on: mac) {
        case .ignoreEcho:
            if readingAnswer { rememberSuppressedEcho() } else { talk.suppressedEchoReply = nil }
            return true
        case .interruptStop:
            talk.suppressedEchoReply = nil
            let wasSpeaking = readingAnswer
            stopSpeaking()
            guard wasSpeaking else { return false }
            if isBusy || !remaining.isEmpty, filing?.stopAfterCurrentFile() != true { cancel() }
            return true
        case .passThrough:
            talk.suppressedEchoReply = nil
            if readingAnswer { stopSpeaking() }
            return false
        }
    }

    private func tendEar(on mac: HostSessionController) async {
        guard talk.ear.phase == .listening else { return }
        let spoken = Self.withoutFillers(talk.ear.text + " " + talk.ear.partial)
        if handleLiveEcho(spoken, on: mac) { return }
        if !spoken.isEmpty { freezeGroundingIfNeeded(for: spoken, on: mac) }
        if spoken != talk.heard {
            talk.heard = spoken
            talk.lastHeard = .now
            return
        }
        guard !spoken.isEmpty else { return }
        let quiet = talk.lastHeard.duration(to: .now)
        let halt = DesktopVoiceCommands(mac.ask.services.preferences.locale).action(spoken)
        if halt == .stop || halt == .pause, AskFinder.isHalting(spoken), isBusy || !remaining.isEmpty {
            guard quiet >= .milliseconds(120) else { return }
            talk.ear.cancel()
            talk.ear.text = ""
            talk.heard = ""
            return await take(utterance: spoken, on: mac)
        }
        var pause = SpeechPause(after: spoken) { self.isCommand($0, on: mac) }
        if pause == .open, SpeechPause.complete.isOver(audio: audioInput?.quiet, text: quiet) {
            if talk.probe?.words != spoken {
                talk.probe = await DesktopTalk.Probe(words: spoken, isExact: namesControl(spoken, on: mac))
            }
            guard talk.ear.phase == .listening, talk.heard == spoken else { return }
            if talk.probe?.isExact == true { pause = .complete }
        }
        if pause.isOver(audio: audioInput?.quiet, text: quiet) { await talk.ear.stop() }
    }

    private func namesControl(_ spoken: String, on mac: HostSessionController) async -> Bool {
        guard let front = availableTarget(on: mac), !mac.ask.services.link.isPending,
              case let .read(look) = await mac.accessibilityReader.readScreenCached(front) else { return false }
        let request = FollowUp.correction(in: spoken) ?? spoken
        switch await AskFinder(model: nil).find(request, in: look.reading) {
        case let .step(item, _, _), let .finger(item, _), let .alreadySet(item), let .needsText(item, _):
            return !item.isInWebPage && !item.isMadeByPage
        default: return false
        }
    }

    func isCommand(_ spoken: String, on mac: HostSessionController) -> Bool {
        if DesktopVoiceCommands(mac.ask.services.preferences.locale).action(spoken) != nil { return true }
        if NavigationCommand(spoken) != nil { return true }
        guard let front = mac.frontmostAppObserver.frontApp() else { return false }
        let place = FrontPlace(name: front.app.name, bundleID: front.app.bundleID.value)
        if mac.ask.services.skills.book.run(for: spoken, front: place) != nil { return true }
        let follow = FollowUp(talk.conversation.subject, front: place.name, apps: talk.apps, pending: pendingCall)
        switch follow.meaning(of: spoken) {
        case .calls, .restore: return true
        case .unclear: return false
        case let .asSaid(text):
            switch CapabilityCall(text, apps: talk.apps) {
            case .openApp, .place, .scroll: return true
            default: return AskFinder.isNavigationCommand(text)
            }
        }
    }

    static func withoutFillers(_ words: String) -> String {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(/^(?:(?:um|uh|hmm|er|erm)[, .!]+)+/.ignoresCase(), with: "")
            .replacing(/^(?:hey[, ]+)?vetro[,.!]*[ ]+/.ignoresCase(), with: "")
        return text
            .wholeMatch(of: /(?:um|uh|hmm|er|erm|ok|okay|thank you|thanks)[.?!]*/.ignoresCase()) == nil ? text : ""
    }
}

extension DesktopAsk {
    func take(utterance: String, on mac: HostSessionController, speakerVerified: Bool? = nil) async {
        let boundVerified = speakerVerified ?? consumeSpokenVerification(on: mac)
        let phrase = SpokenEntry.withoutAddedStop(Self.withoutFillers(utterance))
        guard !phrase.isEmpty, availableTarget(on: mac) != nil else { return }
        if handleUtteranceEcho(phrase, on: mac) { return }
        talk.lastHeard = .now
        talk.notice = nil
        if await handleImmediateUtterance(phrase, on: mac, speakerVerified: boundVerified) { return }
        guard await isFree(on: mac) else { return }
        if append(phrase, on: mac, speakerVerified: boundVerified) { return }
        guard !isBusy && remaining.isEmpty || acceptsNewRequest(phrase, on: mac) else {
            talk.notice = .missed("“\(phrase)” is not a request that Vetro knows. The step still waits.")
            return
        }
        let pending = pendingCall
        if isBusy { talk.conversation.end(.changed) }
        let isNew = FollowUp.correction(in: phrase) == nil
        let rest = isNew ? [] : laterSteps
        let isOwn = isNew || talk.isTrusted
        let keptVerified = isNew || rest.isEmpty || !talk.isFromVoice || talk.isSpeakerVerified
        let preserved = takePreservedGrounding(for: phrase)
        reset()
        restorePreservedGrounding(preserved)
        mode = mac.ask.services.assistant.showOnly ? .show : .review
        applySpokenOrigin(verified: boundVerified && keptVerified)
        words = mac.ask.services.preferences.correcting(phrase)
        await find(on: mac, pending: pending, keeping: rest, trusted: isOwn)
        talk.isSpoken = false
        speakQuestion(on: mac)
    }

    private func handleImmediateUtterance(
        _ phrase: String, on mac: HostSessionController, speakerVerified: Bool
    ) async -> Bool {
        if await handleWatchLearnCommand(phrase, on: mac) { return true }
        if resolvePendingFileChoice(phrase, on: mac) { return true }
        if let action = DesktopVoiceCommands(mac.ask.services.preferences.locale).action(phrase) {
            await perform(action, on: mac, speakerVerified: speakerVerified)
            return true
        }
        if isBusy || !remaining.isEmpty, AskFinder.isHalting(phrase) {
            if filing?.stopAfterCurrentFile() != true { cancel() }
            talk.notice = .missed("Stopped. Say it again if you meant a control in the app.")
            return true
        }
        if awaitsApproval, Self.isConsent(phrase) {
            talk.notice = .approveByHand
            return true
        }
        if Self.isGoingOn(phrase), !remaining.isEmpty {
            if canContinueAnswer || canContinueGuideStep || hasResult || phase == .ended(.done) {
                verifyContinuationSpeaker(on: mac, verified: speakerVerified)
                await next(on: mac)
            } else { talk.notice = .approveByHand }
            return true
        }
        if let index = SpokenPlace.index(in: phrase, of: spokenChoices.count) {
            chooseSpoken(spokenChoices[index], on: mac, speakerVerified: speakerVerified)
            await proceed(on: mac)
            return true
        }
        return false
    }

    private func isFree(on mac: HostSessionController) async -> Bool {
        let limit = ContinuousClock.now + .seconds(4)
        let halts = talk.halts
        talk.waiting += 1
        defer { talk.waiting -= 1 }
        while phase == .looking || phase == .acting, talk.halts == halts {
            guard limit > .now else {
                talk.notice = .missed("Vetro is still busy with the last request. Say “stop” to end it.")
                return false
            }
            guard await (try? Task.sleep(for: .milliseconds(40))) != nil else { return false }
        }
        return talk.halts == halts && availableTarget(on: mac) != nil && !mac.ask.services.link.isPending
    }

    func chooseSpoken(_ control: ScreenControl, on mac: HostSessionController, speakerVerified: Bool? = nil) {
        verifyContinuationSpeaker(on: mac, verified: speakerVerified)
        if case .choose(_, .model) = phase { request?.isGuess = true }
        choose(control, on: mac)
    }

    private func speakQuestion(on mac: HostSessionController) {
        guard case .question = talk.notice, let notice = talk.notice, talk.isOn, !readingAnswer,
              mac.ask.services.preferences.speakReplies else { return }
        beginSpeaking(notice.text, using: mac.ask.services.preferences.synthesizer())
    }

    private func perform(
        _ action: DesktopVoiceCommands.Action,
        on mac: HostSessionController,
        speakerVerified: Bool
    ) async {
        switch action {
        case .stop where isBusy || !remaining.isEmpty || canEdit:
            if filing?.stopAfterCurrentFile() != true { cancel() }
        case .stop: endTalk()
        case .pause: pause(on: mac)
        case .resume:
            verifyContinuationSpeaker(on: mac, verified: speakerVerified)
            await resume(on: mac)
        case let .select(index):
            let choices = spokenChoices
            guard choices.indices.contains(index), !mac.ask.services.link.isPending else { return }
            chooseSpoken(choices[index], on: mac, speakerVerified: speakerVerified)
            await proceed(on: mac)
        }
    }

    private func append(_ phrase: String, on mac: HostSessionController, speakerVerified: Bool) -> Bool {
        guard currentMode == .review, isBusy, goals == nil, layout == nil, let front = planFront,
              phrase.prefixMatch(of: /(?:and then|and|then|also)[, ]+/.ignoresCase()) != nil else { return false }
        if talk.isUndoing || talk.pendingUndoCommit {
            talk.notice = .missed("Finish or cancel the undo step first.")
            return true
        }
        guard let pendingCall else { return false }
        verifyContinuationSpeaker(on: mac, verified: speakerVerified)
        var known = talk.conversation.subject
        var place = FrontPlace(name: front.app.name, bundleID: front.app.bundleID.value)
        for call in [pendingCall] + remaining.compactMap({ CapabilityCall($0.value, apps: talk.apps) }) {
            known.expect(call)
            if case let .openApp(name) = call { place = FrontPlace(name: name, bundleID: "") }
        }
        let reader = Interpreter(apps: talk.apps, skills: mac.ask.services.skills.book)
        var (splitSteps, splitChords): ([String], Set<Int>) = ([], [])
        let reading = reader.read(phrase, after: known, front: place) { text in
            guard let built = try? DesktopPlan.makeWithChords(text) else { return nil }
            (splitSteps, splitChords) = (built.plan.steps.map(\.value), built.rawChords)
            return splitSteps
        }
        guard case let .words(words, nil) = reading,
              remaining.count + words.count < AskPlan.maximum else { return false }
        let steps = words.compactMap { try? AskText($0) }
        guard steps.count == words.count else { return false }
        let chords = Self.preservedRawChords(
            splitSteps: splitSteps, splitRawChords: splitChords, steps: words, keeping: []
        )
        let base = number + remaining.count
        for chord in chords { rawChordSteps.insert(base + chord) }
        remaining.append(contentsOf: steps)
        lengthen(by: steps.count)
        if !talk.planned.isEmpty {
            talk.planned += words.enumerated()
                .map { .init(said: $0.element, isRawChord: chords.contains($0.offset + 1)) }
        }
        talk.conversation.extend(phrase, as: words.map { CapabilityCall($0, apps: talk.apps)?.title ?? $0 })
        return true
    }

    private func acceptsNewRequest(_ phrase: String, on mac: HostSessionController) -> Bool {
        FollowUp.correction(in: phrase) != nil || FollowUp.startsWithVerb(phrase) || isCommand(phrase, on: mac)
            || isReadingRequest(phrase) || GuideRequest.parse(phrase) != nil
    }

    static func isConsent(_ phrase: String) -> Bool {
        let words = phrase.lowercased().split { !$0.isLetter }.map(String.init)
        let one = ["yes", "yeah", "yep", "sure", "approve", "approved", "confirm", "confirmed", "agreed", "accept"]
        let two = ["do it", "go ahead", "go for it", "approve step", "approve it", "approve plan", "yes please"]
        return words.count == 1 && one.contains(words[0]) || two.contains(words.joined(separator: " "))
    }

    static func isGoingOn(_ phrase: String) -> Bool {
        let words = phrase.lowercased().split { !$0.isLetter }.joined(separator: " ")
        return ["continue", "next step", "go on", "carry on", "keep going"].contains(words)
    }
}
