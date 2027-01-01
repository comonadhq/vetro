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
        guard talk.isOn else { return draft.phase == .preparing && talk.prompt.isOpen ? .asking : .off }
        if case .blocked = talk.notice { return .held }
        if talk.ear.phase == .preparing, talk.prompt.isOpen { return .asking }
        return talk.ear.phase == .listening || talk.hasListened ? .listening : .starting
    }

    func openEar(
        on mac: HostSessionController, using input: (@MainActor (MacAudioInput) -> any DictationInput)?
    ) async {
        let front: FrontApp
        switch target(on: mac) {
        case let .ready(app): front = app
        case let .blocked(block):
            talk.notice = .blocked(block)
            return
        }
        if case .blocked = talk.notice { talk.notice = nil }
        let options = mac.ask.services.preferences
        let phone = talk.phone
        let names = options.hearNames && phone == nil ? await controlNames(in: front, on: mac) : []
        guard !Task.isCancelled, talk.isOn, talk.phone == phone, !talk.ear.isRecording,
              availableTarget(on: mac) == front else { return }
        let audio = phone.map(MacAudioInput.init(phone:))
            ?? makeTalkAudioInput(front: front, names: names, on: mac)
        audioInput = audio
        talk.ear.text = ""
        talk.heard = ""
        talk.suppressedEchoReply = nil
        talk.prompt = phone == nil ? MicrophonePrompt(options.microphones.access()) : .none
        noteEarFront(front, on: mac)
        talk.ear.start(
            with: input?(audio) ?? options.speech.backend(audio),
            locale: options.locale,
            recoverAudio: true,
            completed: { [weak self, weak mac] in
                guard let self, let mac, self.talk.isOn else { return }
                let words = self.talk.ear.text
                let halts = self.talk.halts
                let speakerVerified = self.consumeSpokenVerification(on: mac, from: audio)
                let capturedNearSpeech = self.talk.heardDuringSpeech || self.isWithinUntrustedSpeechWindow
                self.talk.heardDuringSpeech = false
                self.talk.ear.text = ""
                self.talk.waiting += 1
                Task {
                    self.talk.waiting -= 1
                    guard self.talk.halts == halts else { return }
                    await self.take(
                        utterance: words,
                        on: mac,
                        speakerVerified: speakerVerified,
                        capturedNearSpeech: capturedNearSpeech,
                        byPhone: phone != nil
                    )
                }
            },
            ended: { [weak self, weak mac] _ in
                guard let self, let mac, self.talk.isOn, self.hasLeftEar(on: mac) else { return }
                self.dropWords()
            },
            transcript: { [weak self, weak mac] words, isFinal in
                guard let self, let mac else { return words }
                return self.filterIncomingTranscript(words, isFinal: isFinal, on: mac)
            },
            while: { [weak self, weak mac] in
                guard let self, let mac, self.talk.isOn else { return false }
                return self.stays(in: front, on: mac)
            }
        )
    }

    private func filterIncomingTranscript(
        _ words: String, isFinal: Bool, on mac: HostSessionController
    ) -> String {
        let cleaned = Self.withoutFillers(words)
        guard !cleaned.isEmpty else { return words }
        guard talk.recentSpeech != nil || talk.suppressedEchoReply != nil else {
            if isWithinUntrustedSpeechWindow { talk.heardDuringSpeech = true }
            return words
        }
        switch echoDecision(for: cleaned, on: mac) {
        case .ignoreEcho:
            if isFinal, !readingAnswer { talk.suppressedEchoReply = nil } else { rememberSuppressedEcho() }
            talk.heard = ""
            audioInput?.clearSpeechSamples()
            return ""
        case .interruptStop where readingAnswer:
            stopEchoInterrupt()
            return ""
        case .passThrough where readingAnswer:
            talk.heardDuringSpeech = true
            talk.suppressedEchoReply = nil
            if cleaned.count >= 2 || isFinal { stopSpeaking() }
            return words
        case .interruptStop, .passThrough:
            if isWithinUntrustedSpeechWindow { talk.heardDuringSpeech = true }
            talk.suppressedEchoReply = nil
            return words
        }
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
            audioInput?.clearSpeechSamples()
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
            audioInput?.clearSpeechSamples()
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

    func tendEar(on mac: HostSessionController) async {
        guard talk.ear.phase == .listening else { return }
        let spoken = Self.withoutFillers(talk.ear.text + " " + talk.ear.partial)
        if handleLiveEcho(spoken, on: mac) { return }
        if !spoken.isEmpty { freezeGroundingIfNeeded(for: spoken, on: mac) }
        if spoken != talk.heard {
            talk.hear(spoken)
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
        if pause.isOver(audio: audioInput?.quiet, text: quiet) { Task { await talk.ear.stop() } }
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
}

extension DesktopAsk {
    func take(
        utterance: String,
        on mac: HostSessionController,
        speakerVerified: Bool? = nil,
        capturedNearSpeech: Bool? = nil,
        byPhone: Bool = false
    ) async {
        let boundVerified = speakerVerified ?? consumeSpokenVerification(on: mac)
        let byPhone = byPhone || talk.phone != nil
        let phrase = SpokenEntry.withoutAddedStop(Self.withoutFillers(utterance))
        guard !phrase.isEmpty, availableTarget(on: mac) != nil else { return }
        let nearSpeech = capturedNearSpeech ?? (talk.heardDuringSpeech || isWithinUntrustedSpeechWindow)
        talk.heardDuringSpeech = false
        if handleUtteranceEcho(phrase, on: mac) { return }
        if byPhone, isStopBesideTheHand(phrase, on: mac) {
            if talk.phone != nil { endTalk(halts: false) }
            return
        }
        let speechTrusted = !byPhone
            && (!nearSpeech || (mac.ask.services.voiceprint.isEnabled && boundVerified))
        talk.lastHeard = .now
        talk.notice = nil
        if await handleImmediateUtterance(
            phrase, on: mac, speakerVerified: boundVerified, isTrusted: speechTrusted, byPhone: byPhone
        ) { return }
        guard await isFree(on: mac) else { return }
        if append(
            phrase, on: mac, speakerVerified: boundVerified, isTrusted: speechTrusted, byPhone: byPhone
        ) { return }
        guard !isBusy && remaining.isEmpty || acceptsNewRequest(phrase, on: mac) else {
            talk.notice = .missed("“\(phrase)” isn’t a request that Vetro knows. The step still waits.")
            return
        }
        let pending = pendingCall
        if isBusy { talk.conversation.end(.changed) }
        let isNew = FollowUp.correction(in: phrase) == nil
        let rest = isNew ? [] : laterSteps
        let isOwn = (isNew || talk.isTrusted) && speechTrusted
        let keptVerified = isNew || rest.isEmpty || !talk.isFromVoice || talk.isSpeakerVerified
        let preserved = takePreservedGrounding(for: phrase)
        reset()
        talk.isPhoneRequest = byPhone
        if byPhone { talk.isHeardByPhone = true }
        restorePreservedGrounding(preserved)
        mode = mac.ask.services.assistant.showOnly ? .show : .review
        applySpokenOrigin(verified: boundVerified && keptVerified)
        let request = mac.ask.services.preferences.correcting(phrase)
        if byPhone { talk.rememberPhone(request) }
        words = request
        await find(on: mac, pending: pending, keeping: rest, trusted: isOwn, isTyped: false)
        talk.isSpoken = false
        speakQuestion(on: mac)
    }

    private func isStopBesideTheHand(_ phrase: String, on mac: HostSessionController) -> Bool {
        guard !talk.isPhoneRequest, isBusy || !remaining.isEmpty || canEdit || holdsEar else { return false }
        let action = DesktopVoiceCommands(mac.ask.services.preferences.locale).action(phrase)
        return action == .stop || action == nil && AskFinder.isHalting(phrase)
    }

    private func handleImmediateUtterance(
        _ phrase: String, on mac: HostSessionController, speakerVerified: Bool, isTrusted: Bool, byPhone: Bool
    ) async -> Bool {
        if await handleWatchLearnCommand(
            phrase, on: mac, origin: .voice(verified: speakerVerified, trusted: isTrusted)
        ) { return true }
        if resolvePendingFileChoice(phrase, on: mac) {
            if byPhone { (talk.isHeardByPhone, talk.isPhoneRequest) = (true, true) }
            return true
        }
        if let action = DesktopVoiceCommands(mac.ask.services.preferences.locale).action(phrase) {
            await perform(
                action, on: mac, speakerVerified: speakerVerified, isTrusted: isTrusted, byPhone: byPhone
            )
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
                talk.noteSpeech(isTrusted: isTrusted, isByPhone: byPhone)
                await next(on: mac)
            } else { talk.notice = .approveByHand }
            return true
        }
        if let index = SpokenPlace.index(in: phrase, of: spokenChoices.count) {
            chooseSpoken(spokenChoices[index], on: mac, speakerVerified: speakerVerified)
            talk.noteSpeech(isTrusted: isTrusted, isByPhone: byPhone)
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
        speakerVerified: Bool,
        isTrusted: Bool,
        byPhone: Bool
    ) async {
        switch action {
        case .stop where isBusy || !remaining.isEmpty || canEdit:
            if filing?.stopAfterCurrentFile() != true { cancel() }
        case .stop: endTalk()
        case .pause: pause(on: mac)
        case .resume:
            verifyContinuationSpeaker(on: mac, verified: speakerVerified)
            talk.noteSpeech(isTrusted: isTrusted, isByPhone: byPhone)
            await resume(on: mac)
        case let .select(index):
            let choices = spokenChoices
            guard choices.indices.contains(index), !mac.ask.services.link.isPending else { return }
            chooseSpoken(choices[index], on: mac, speakerVerified: speakerVerified)
            talk.noteSpeech(isTrusted: isTrusted, isByPhone: byPhone)
            await proceed(on: mac)
        }
    }

    private func append(
        _ phrase: String, on mac: HostSessionController, speakerVerified: Bool, isTrusted: Bool, byPhone: Bool
    ) -> Bool {
        guard currentMode == .review, isBusy, goals == nil, layout == nil, let front = planFront,
              phrase.prefixMatch(of: /(?:and then|and|then|also)[, ]+/.ignoresCase()) != nil else { return false }
        if talk.isUndoing || talk.pendingUndoCommit {
            talk.notice = .missed("Finish or cancel the undo step first.")
            return true
        }
        guard let pendingCall else { return false }
        verifyContinuationSpeaker(on: mac, verified: speakerVerified)
        talk.noteSpeech(isTrusted: isTrusted, isByPhone: byPhone)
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
        if byPhone { talk.rememberPhone(([phrase] + words).joined(separator: " ")) }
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

    private func noteEarFront(_ front: FrontApp, on mac: HostSessionController) {
        #if VETRO_WORD_LINE
            if talk.phone != nil, let last = talk.earFront, last != front {
                mac.ask.services.phones.ear?.dropEarlyWords()
            }
        #endif
        talk.earFront = front
    }

    func isNextStep(_ spoken: String, on mac: HostSessionController) -> Bool {
        guard awaitsApproval, FollowUp.correction(in: spoken) == nil, !AskFinder.isHalting(spoken),
              !Self.isConsent(spoken), !Self.isGoingOn(spoken),
              DesktopVoiceCommands(mac.ask.services.preferences.locale).action(spoken) == nil else { return false }
        return acceptsNewRequest(spoken, on: mac)
    }

    private func acceptsNewRequest(_ phrase: String, on mac: HostSessionController) -> Bool {
        FollowUp.correction(in: phrase) != nil || FollowUp.startsWithVerb(phrase) || isCommand(phrase, on: mac)
            || isReadingRequest(phrase) || GuideRequest.parse(phrase) != nil
    }
}
