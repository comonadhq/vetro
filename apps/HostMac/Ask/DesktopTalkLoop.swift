import AskEngine
import CoreProtocol
import Foundation

extension DesktopAsk {
    func beginTalk(
        on mac: HostSessionController,
        using input: (@MainActor (MacAudioInput) -> any DictationInput)? = nil
    ) {
        guard !talk.isOn, !draft.isRecording, mac.ask.isOn, mac.activeSessionID == nil,
              mac.currentInputBlock == nil, !mac.ask.services.link.isPending else { return }
        (talk.isOn, talk.hasListened, talk.notice, talk.lastHeard) = (true, false, nil, .now)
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
        talk.heardDuringSpeech = false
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
        guard !endsTalk(on: mac) else { return }
        if talk.heard.isEmpty, !isHearing, !readingAnswer { settle(on: mac) }
        let isTyping = phase == .idle && !words.isEmpty
        if talk.ear.isRecording {
            if isTyping, talk.heard.isEmpty { return talk.ear.cancel() }
            if hasLeftEar(on: mac) { return dropWords() }
            await tendEar(on: mac)
        } else if replacement == nil, !mac.ask.services.link.isPending, !isTyping {
            await openEar(on: mac, using: input)
        }
    }

    private func endsTalk(on mac: HostSessionController) -> Bool {
        guard mac.ask.isOn, mac.activeSessionID == nil else {
            endTalk()
            talk.forgetAll()
            return true
        }
        if mac.currentInputBlock != nil {
            endTalk(because: DesktopVoiceEnd(leaving: target(on: mac)))
            talk.forgetAll()
            return true
        }
        if readingAnswer {
            talk.lastHeard = .now
            if speech?.isSpeaking == false { stopSpeaking() }
        }
        if let failure = talk.ear.failure {
            endTalk()
            fail(failure, on: mac)
            return true
        }
        talk.hasListened = talk.hasListened || talk.ear.phase == .listening
        if isBusy { talk.lastHeard = max(talk.lastHeard, talk.changedAt) }
        if stage == .asking { talk.lastHeard = .now }
        let isQuiet = talk.lastHeard.duration(to: .now) >= DesktopTalk.longestQuiet
        let dead = talk.ear.phase == .listening ? deadMicrophone : nil
        guard let end = dead ?? (isQuiet ? .quiet : nil) else { return !talk.isOn }
        endTalk(because: end)
        return true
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
}
