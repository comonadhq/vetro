import AccessibilityReader
import AppKit
import AskEngine
import Commander
import CoreProtocol
import Foundation

extension DesktopTalk {
    enum Stage: Equatable {
        case off, starting, asking, held, listening, hearing, thinking, review, acting, speaking
    }
}

extension DesktopAsk {
    func beginVoice(on mac: HostSessionController) {
        guard !draft.isRecording, phase == .idle, let front = availableTarget(on: mac) else { return }
        let options = mac.ask.services.preferences
        let apps = mac.ask.services.applications.otherApps(from: front).filter { options.permits($0.bundleID) }
        let names = options.spokenNames.values.sorted()
        let hints = ["Vetro", front.app.name] + names + apps.prefix(30).map(\.name)
        let input = MacAudioInput(
            uid: options.input,
            echo: options.echo,
            hints: hints,
            captureAudio: mac.ask.services.voiceprint.isEnabled
        )
        audioInput = input
        dictate(on: mac, using: options.speech.backend(input))
    }

    func beginCommands(on mac: HostSessionController) {
        let options = mac.ask.services.preferences
        let phrases = DesktopVoiceCommands(options.locale)
        let input = MacAudioInput(
            uid: options.input,
            echo: options.echo,
            hints: phrases.vocabulary,
            captureAudio: mac.ask.services.voiceprint.isEnabled
        )
        listenForCommands(on: mac, using: options.speech.backend(input, reviewCommands: phrases), audio: input)
    }

    func transcribe(_ words: String, final: Bool) -> String {
        var phrase = words
        if waitingForWake {
            let prefix = wakePrefix.map { $0.duration(to: .now) < .seconds(2) } == true
            let candidate = prefix ? "Hey " + words : words
            guard let call = candidate.firstMatch(of: /\bhey[, ]+vetro\b[,.!? ]*/.ignoresCase()) else {
                if final {
                    wakePrefix = words.contains(/\bhey[.,!? ]*$/.ignoresCase()) ? .now : nil
                    audioInput?.clearSpeechSamples()
                }
                return ""
            }
            if final {
                waitingForWake = false
                wakePrefix = nil
            }
            phrase = String(candidate[call.range.upperBound...])
        }
        if draft.text.isEmpty {
            phrase = phrase.replacing(/^(?:(?:okay|ok|um|uh|hmm)[, .!]+)+/.ignoresCase(), with: "")
            if phrase.wholeMatch(of: /(?:ok|okay|um|uh|hmm)[.?!]*/.ignoresCase()) != nil {
                if final { audioInput?.clearSpeechSamples() }
                return ""
            }
        }
        guard !phrase.isEmpty else {
            if final { audioInput?.clearSpeechSamples() }
            return ""
        }
        lastPhrase = .now
        return phrase
    }

    func monitorVoice(_ style: DesktopPreferences.Listening, on mac: HostSessionController, front: FrontApp) {
        voiceWatch?.cancel()
        voiceWatch = Task { [weak self, weak mac] in
            guard let limit = self?.talk.longestDictation else { return }
            let deadline = ContinuousClock.now + limit
            while await (try? Task.sleep(for: .milliseconds(100))) != nil {
                guard !Task.isCancelled, let self, let mac else { return }
                guard self.availableTarget(on: mac) == front else {
                    self.draft.clear()
                    self.talk.notice = .ended(DesktopVoiceEnd(leaving: self.target(on: mac)))
                    return
                }
                guard self.draft.isRecording else { return }
                if self.draft.phase == .listening, let end = self.deadMicrophone {
                    self.draft.cancel()
                    self.talk.notice = .ended(end)
                    return
                }
                guard style == .continuous || deadline > .now else {
                    let end = self.waitingForWake ? DesktopVoiceEnd.wakeTime : .timeUp
                    await self.draft.stop()
                    self.talk.notice = .ended(end)
                    return
                }
                guard style == .pause || style == .wake, let last = self.lastPhrase,
                      self.draft.phase == .listening, !self.waitingForWake else { continue }
                let spoken = self.draft.text + " " + self.draft.partial
                let unfinished = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased().contains(/(?:then|and|to|show me|open|type|into|switch to)$/)
                if last.duration(to: .now) > .milliseconds(unfinished ? 2100 : 1100) {
                    await self.draft.stop()
                    return
                }
            }
        }
    }

    func rememberPointer(on mac: HostSessionController) {
        guard mac.ask.services.preferences.pointing, let first = NSScreen.screens.first else {
            pointingAt = nil
            return
        }
        let point = NSEvent.mouseLocation
        pointingAt = CGPoint(x: point.x, y: first.frame.maxY - point.y)
    }

    func pointedControl(_ next: Request, in look: ScreenLook, on mac: HostSessionController) async -> Bool {
        let phrase = next.words.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".? "))
        guard let resolved = await resolvePointedCandidates(for: next, phrase: phrase, in: look, on: mac) else {
            return false
        }
        guard canContinue(next, on: mac) else { return true }
        guard case let .matched(item) = resolved else {
            if case let .refused(end) = resolved { finish(end) }
            return true
        }
        if phrase == "scroll down here" || phrase == "scroll up here" {
            if currentMode == .show {
                next.isGuideScroll = true
                phase = .show(item, .exactName)
                return true
            }
            await proposeScroll(down: phrase.contains("down"), near: item, in: look, request: next, on: mac)
            return true
        }
        let finding = Self.findingForPointed(item, phrase: phrase, in: look.reading, allowFieldEntry: false)
        let action: AskAction = if case let .step(_, stepAction, _) = finding { stepAction } else { .press }
        guard case .ready = await mac.accessibilityReader.prepare(action, on: item, of: look),
              canContinue(next, on: mac) else {
            if request === next { finish(.changed) }
            return true
        }
        if next.helpName != nil {
            next.help = await mac.accessibilityReader.explanation(
                of: item, in: look, while: next.permission(on: mac)
            )
            guard canContinue(next, on: mac) else { return true }
            phase = .show(item, .exactName)
            return true
        }
        take(finding, on: mac)
        return true
    }
}

extension DesktopAsk {
    var spokenChoices: [ScreenControl] {
        guard case let .choose(items, _) = phase, request?.browsingControls == false,
              currentMode == .review, items.count > 1, items.count <= AskFinder.mostChoices else { return [] }
        return items
    }

    func listenForCommands(
        on mac: HostSessionController,
        using backend: any DictationInput,
        audio: MacAudioInput? = nil
    ) {
        let link = mac.ask.services.link
        guard !link.isPending, replacement == nil, !commands.isRecording, !draft.isRecording, !readingAnswer,
              canPause || isPaused, let planFront, availableTarget(on: mac) == planFront else { return }
        let scope = UUID()
        commandID = scope
        missedCommand = false
        commands.start(
            with: backend,
            locale: mac.ask.services.preferences.locale,
            ended: { [weak self, weak mac] _ in
                guard let self, let mac else { return }
                self.fail(self.commands.failure, on: mac)
            },
            transcript: { [weak self, weak mac] words, final in
                guard let self, let mac, self.commandID == scope else { return "" }
                if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   self.isWithinUntrustedSpeechWindow {
                    self.talk.heardDuringSpeech = true
                }
                if final {
                    self.handleCommand(words, on: mac, audio: audio)
                }
                return ""
            },
            while: { [weak self, weak mac] in
                guard let self, let mac, self.commandID == scope, self.isBusy, !self.readingAnswer else {
                    audio?.clearSpeechSamples()
                    return false
                }
                let allowed = !mac.ask.services.link.isPending && self.availableTarget(on: mac) == planFront
                if !allowed { audio?.clearSpeechSamples() }
                return allowed
            }
        )
    }

    private func handleCommand(_ words: String, on mac: HostSessionController, audio: MacAudioInput?) {
        let locale = mac.ask.services.preferences.locale
        missedCommand = true
        let nearSpeech = talk.heardDuringSpeech || isWithinUntrustedSpeechWindow
        talk.heardDuringSpeech = false
        guard let action = DesktopVoiceCommands(locale).action(words) else {
            audio?.clearSpeechSamples()
            return
        }
        switch action {
        case .stop:
            audio?.clearSpeechSamples()
            cancel()
        case .pause:
            audio?.clearSpeechSamples()
            pause(on: mac)
        case let .select(index):
            let verified = consumeSpokenVerification(on: mac, from: audio)
            let speechTrusted = !nearSpeech || (mac.ask.services.voiceprint.isEnabled && verified)
            let choices = spokenChoices
            guard commands.isRecording, choices.indices.contains(index),
                  !mac.ask.services.link.isPending else { return }
            chooseSpoken(choices[index], on: mac, speakerVerified: verified)
            if !speechTrusted { talk.isTrusted = false }
            if !canPause { commands.clear() }
            Task { await proceed(on: mac) }
        case .resume:
            let verified = consumeSpokenVerification(on: mac, from: audio)
            let speechTrusted = !nearSpeech || (mac.ask.services.voiceprint.isEnabled && verified)
            guard isPaused else { return }
            let paused = phase
            let id = commandID
            verifyContinuationSpeaker(on: mac, verified: verified)
            if !speechTrusted { talk.isTrusted = false }
            Task { [weak self, weak mac] in
                guard let self, let mac, self.commandID == id, self.commands.isRecording, self.phase == paused else {
                    return
                }
                await self.resume(on: mac)
            }
        }
    }
}

struct DesktopVoiceCommands {
    enum Action: Equatable { case stop, pause, resume, select(Int) }

    let stop: String
    let pause: String
    let resume: String
    let choices: [String]
    private let numeric: [String]
    private let higherNumbers: [String]
    private let language: String
    var vocabulary: [String] { [stop, pause, resume] + choices + higherNumbers }

    func transcribe(
        _ samples: [Float], using recognize: @Sendable ([Float], [String]) async throws -> String
    ) async throws -> String {
        guard let start = samples.firstIndex(where: { abs($0) > 0.0001 }),
              let end = samples.lastIndex(where: { abs($0) > 0.0001 }) else { return "" }
        let speech = samples[start ... end]
        func read(lead: Int, tail: Int, hint: [String]? = nil) async throws -> String {
            try Task.checkCancellation()
            let signal = [Float](repeating: 0, count: lead) + speech + [Float](repeating: 0, count: tail)
            let words = try await recognize(Array(signal), hint ?? vocabulary)
            try Task.checkCancellation()
            return words
        }
        let first = try await read(lead: 4800, tail: 8800)
        let second = try await read(lead: 2400, tail: 6400)
        let initial = action(first)
        let check = action(second)
        if initial == nil && check == nil {
            guard speech.count <= 32000, Self.short(first), Self.short(second) else { return "" }
            return try await retryHalt { hints, confirm in
                try await read(lead: confirm ? 4800 : 2400, tail: confirm ? 8800 : 6400, hint: hints)
            }
        }
        if initial == check { return first }
        guard initial == nil || check == nil, let candidate = initial ?? check,
              initial != nil || candidate == .stop || candidate == .pause else { return "" }
        let third = try await read(lead: 6400, tail: 9600)
        return action(third) == candidate ? third : ""
    }

    private static func short(_ phrase: String) -> Bool {
        let word = phrase.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return (1 ... 14).contains(word.count) && word.allSatisfy(\.isLetter)
    }

    private func retryHalt(_ read: ([String], Bool) async throws -> String) async throws -> String {
        let basic = [stop, pause, resume]
        var previous: Action?
        for hints in [choices + basic, basic + basic] {
            let word = try await read(hints, false)
            guard let candidate = action(word) else { continue }
            guard candidate == .stop || candidate == .pause,
                  previous == nil || previous == candidate else { return "" }
            previous = candidate
            if let other = try await action(read(hints, true)) { return other == candidate ? word : "" }
        }
        return ""
    }

    init(_ locale: Locale) {
        let verb: String
        let numbers: [String]
        language = locale.language.languageCode?.identifier ?? "en"
        switch language {
        case "fr":
            (stop, pause, resume, verb) = ("Arrête", "Pause", "Reprendre", "Option ")
            numbers = ["un", "deux", "trois", "quatre", "cinq", "six", "sept", "huit", "neuf", "dix"]
        case "de":
            (stop, pause, resume, verb) = ("Stopp", "Pause", "Fortsetzen", "Option ")
            numbers = ["eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn"]
        case "es":
            (stop, pause, resume, verb) = ("Detente", "Pausa", "Reanudar", "Elige ")
            numbers = ["uno", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez"]
        case "it":
            (stop, pause, resume, verb) = ("Fermati", "Pausa", "Riprendi", "Scegli ")
            numbers = ["uno", "due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci"]
        case "pt":
            (stop, pause, resume, verb) = ("Parar", "Pausa", "Retomar", "Escolha ")
            numbers = ["um", "dois", "três", "quatro", "cinco", "seis", "sete", "oito", "nove", "dez"]
        case "ja":
            (stop, pause, resume, verb) = ("停止", "一時停止", "再開", "")
            numbers = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        case "ko":
            (stop, pause, resume, verb) = ("중지", "일시 정지", "계속", "")
            numbers = ["일", "이", "삼", "사", "오", "육", "칠", "팔", "구", "십"]
        case "zh":
            (stop, pause, resume, verb) = ("停止", "暂停", "继续", "选择")
            numbers = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        case "ru":
            (stop, pause, resume, verb) = ("Стоп", "Пауза", "Продолжить", "Выбери ")
            numbers = ["один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять"]
        default:
            (stop, pause, resume, verb) = ("Stop", "Pause", "Resume", "Choose ")
            numbers = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        }
        let suffix = language == "ja" ? "番を選択" : language == "ko" ? "번 선택" : ""
        choices = numbers.prefix(5).map { verb + $0 + suffix }
        higherNumbers = numbers.dropFirst(5).map { verb + $0 + suffix }
        numeric = choices.indices.map { verb + String($0 + 1) + suffix }
    }

    func action(_ words: String) -> Action? {
        let phrase = words.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacing(/^vetro[ ,，、]+/, with: "")
            .replacing(/\s+/, with: " ")
        let input = normalized(phrase)
        if [stop.lowercased(), "stop", "cancel", "never mind", "no"].contains(input) { return .stop }
        if [pause.lowercased(), "pause", "wait", "hold on"].contains(input) { return .pause }
        if input == resume.lowercased() || input == "resume" { return .resume }
        for index in choices.indices {
            if input == choices[index].lowercased() || input == numeric[index].lowercased() {
                return .select(index)
            }
        }
        return nil
    }

    private func normalized(_ phrase: String) -> String {
        switch language {
        case "de": return phrase.replacing(/^wähle[ ]/, with: "option ")
        case "fr": return phrase.replacing(/^choisis?[ ]/, with: "option ")
        case "pt": return phrase == "pare" ? stop.lowercased() : phrase
        case "zh":
            return phrase.replacing("選擇", with: "选择").replacing("暫停", with: "暂停")
                .replacing("繼續", with: "继续").replacing(" ", with: "")
        case "ko":
            let compact = phrase.replacing(" ", with: "")
            if compact == "재개" { return resume }
            if compact == "일시정지" { return pause }
            let numbers = ["한", "두", "세", "네", "다섯"]
            for index in choices.indices {
                if compact == numbers[index] + "번선택" || compact == choices[index].replacing(" ", with: "")
                    || compact == numeric[index].replacing(" ", with: "") {
                    return choices[index]
                }
            }
            return phrase
        default: return phrase
        }
    }
}

extension DesktopAsk.Request {
    var helpName: String? {
        let question = words.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".? "))
        if question == "what is this" { return "this" }
        guard let match = question.wholeMatch(of: /what does (?:the )?(.+?)(?: button| switch| control)? do/) else {
            return nil
        }
        return match.1.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
    }
}

extension DesktopAsk {
    func speakReply(for current: Request, on mac: HostSessionController) {
        let options = mac.ask.services.preferences
        guard options.speakReplies, !readingAnswer, !draft.isRecording, !commands.isRecording,
              !mac.ask.services.link.isPending, !current.visualSearch, current.words == words,
              !words.isEmpty, canContinue(current, on: mac) else { return }
        switch phase {
        case let .choose(controls, _):
            guard let overview, !overview.isQuestion else { return }
            let answer = WindowAnswer(words, controls: controls, kind: nil, partial: overview.isPartial) {
                place(of: $0)?.description
            }
            readAnswer(answer, on: mac, using: options.synthesizer())
        case .show where current.help != nil:
            speakHelp(on: mac, using: options.synthesizer())
        case .reading:
            speakReading(on: mac, using: options.synthesizer(), automatic: true)
        default: break
        }
    }

    func place(of control: ScreenControl) -> ControlPlace? {
        frame(of: control).flatMap { ControlPlace(target: $0, screens: NSScreen.screens.map(\.frame)) }
    }

    func speakHelp(on mac: HostSessionController, using voice: any AnswerSpeech) {
        guard case let .show(item, _) = phase, let request, let help = request.help,
              !draft.isRecording, !commands.isRecording, !readingAnswer, canContinue(request, on: mac) else { return }
        beginSpeaking(item.name + ". " + help, using: voice)
    }

    func echoDecision(for spoken: String, on mac: HostSessionController) -> SpeechEchoFilter.Decision {
        let commands = DesktopVoiceCommands(mac.ask.services.preferences.locale)
        let isStop: (String) -> Bool = { phrase in
            commands.action(phrase) == .stop || SpeechEchoFilter.isDefaultStop(phrase)
        }
        let primary = SpeechEchoFilter.filterEcho(spoken, against: talk.recentSpeech, isStop: isStop)
        if case .passThrough = primary, let suppressed = talk.suppressedEchoReply {
            guard readingAnswer || suppressed.expiresAt > .now else {
                talk.suppressedEchoReply = nil
                return primary
            }
            let carry = SpeechEchoFilter.RecentSpeech(text: suppressed.text, spokeAt: .now, isSpeaking: true)
            return SpeechEchoFilter.filterEcho(spoken, against: carry, isStop: isStop)
        }
        return primary
    }

    func rememberSuppressedEcho() {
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

    func stopEchoInterrupt() {
        talk.suppressedEchoReply = nil
        stopSpeaking()
        talk.ear.cancel()
        talk.ear.text = ""
        talk.heard = ""
        if isBusy || !remaining.isEmpty, filing?.stopAfterCurrentFile() != true { cancel() }
    }

    static func withoutFillers(_ words: String) -> String {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(/^(?:(?:um|uh|hmm|er|erm)[, .!]+)+/.ignoresCase(), with: "")
            .replacing(/^(?:hey[, ]+)?vetro[,.!]*[ ]+/.ignoresCase(), with: "")
        return text
            .wholeMatch(of: /(?:um|uh|hmm|er|erm|ok|okay|thank you|thanks)[.?!]*/.ignoresCase()) == nil ? text : ""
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
