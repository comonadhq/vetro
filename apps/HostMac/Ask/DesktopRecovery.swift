import AccessibilityReader
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation
import Observation

extension DesktopAsk {
    func locateAgain(
        _ control: ScreenControl, method: AskMethod, in current: Request, on mac: HostSessionController
    ) async {
        let link = mac.ask.services.link
        guard !link.isPending, current.label == nil, retrying == nil, current.movedControl == nil,
              let earlier = current.look, !AskFinder.needsFinger(control, in: earlier.reading),
              control.kind != .field, control.kind != .onOffSwitch else { return finish(.changed) }
        phase = .looking
        let result = await current.read(on: mac, retry: false, labels: false)
        guard canContinue(current, on: mac) else { return }
        guard case let .read(look) = result, let found = look.relocated(control, from: earlier),
              !AskFinder.needsFinger(found, in: look.reading) else { return finish(.changed) }
        let check = await mac.accessibilityReader.prepare(.press, on: found, of: look)
        guard canContinue(current, on: mac) else { return }
        guard case .ready = check, !link.isPending, !mac.ask.services.assistant.showOnly else {
            return finish(.changed)
        }
        current.look = look
        current.movedControl = found
        phase = .choose([found], method)
    }

    var canBrowseControls: Bool {
        guard currentMode == .review || currentMode == .show, let request, let look = request.look,
              look.window != nil, !look.reading.isQuestion, NamedField(request.words) == nil else { return false }
        switch phase {
        case .choose(_, .model), .show(_, .model): return true
        default: return false
        }
    }

    func browseControls(on mac: HostSessionController) async {
        guard canBrowseControls, !mac.ask.services.link.isPending, let request,
              let window = request.look?.window, canContinue(request, on: mac) else { return }
        phase = .looking
        let answer = await request.read(on: mac, retry: false, labels: false)
        guard canContinue(request, on: mac) else { return }
        guard !mac.ask.services.link.isPending, case let .read(look) = answer,
              !look.reading.isQuestion, look.window == window else { return finish(.changed) }
        let fieldsOnly = !AskFinder.canNameButton(request.words)
        let eligible = look.locatedControls.filter { !fieldsOnly || $0.kind == .field }
        guard !eligible.isEmpty else { return finish(.nothingFound) }
        request.look = look
        request.browsingControls = true
        phase = .choose(eligible, .exactName)
    }

    static func matchingControls(_ controls: [ScreenControl], filter: String) -> [ScreenControl] {
        let name = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? controls : controls.filter { $0.name.localizedStandardContains(name) }
    }

    var overview: DesktopOverview? {
        guard currentMode == .explore, let look = request?.look else { return nil }
        return DesktopOverview(reading: look.reading, controls: look.locatedControls)
    }

    func returnToControls(on mac: HostSessionController) {
        guard currentMode == .explore, case .show = phase, let request,
              let look = request.look, canContinue(request, on: mac) else { return }
        phase = .choose(look.locatedControls, .exactName)
    }

    func refreshControls(on mac: HostSessionController) async {
        guard currentMode == .explore, case .choose = phase, let current = request,
              words.utf8.count <= AskWireLimits.maxRequestBytes, canContinue(current, on: mac) else { return }
        current.stop.set()
        await start(words, on: mac)
    }

    var isWithinUntrustedSpeechWindow: Bool {
        if readingAnswer { return true }
        if let endedAt = talk.lastSpeechEndedAt, endedAt.duration(to: .now) < DesktopTalk.speechUntrustedTail {
            return true
        }
        if let recent = talk.recentSpeech,
           recent.isSpeaking || recent.spokeAt.duration(to: .now) < DesktopTalk.speechUntrustedTail {
            return true
        }
        return false
    }

    func beginSpeaking(_ text: String, using voice: any AnswerSpeech) {
        guard talk.phone == nil else { return }
        speech = voice
        talk.lastSpeechEndedAt = nil
        talk.suppressedEchoReply = nil
        talk.recentSpeech = SpeechEchoFilter.RecentSpeech(text: text, spokeAt: .now, isSpeaking: true)
        voice.read(text)
    }

    func readAnswer(_ answer: WindowAnswer, on mac: HostSessionController, using voice: any AnswerSpeech) {
        guard currentMode == .explore, case let .choose(controls, _) = phase,
              let current = request, !draft.isRecording, !commands.isRecording, !readingAnswer,
              let summary = answer.summary, answer.evidence.allSatisfy(controls.contains),
              canContinue(current, on: mac) else { return }
        let caveat = overview?.isPartial == true ? "Vetro could only read part of this window. " : ""
        let unknown = answer.unknownStates == 0 ? "" : " Switches with unknown state: \(answer.unknownStates)."
        beginSpeaking(caveat + summary + unknown, using: voice)
    }

    func stopSpeaking() {
        let wasSpeaking = speech != nil || talk.recentSpeech?.isSpeaking == true
        if wasSpeaking { talk.lastSpeechEndedAt = .now }
        if let previous = talk.recentSpeech, previous.isSpeaking {
            talk.recentSpeech = SpeechEchoFilter.RecentSpeech(
                text: previous.text, spokeAt: .now, isSpeaking: false
            )
            if let suppressed = talk.suppressedEchoReply, suppressed.text == previous.text {
                talk.suppressedEchoReply = DesktopTalk.SuppressedEcho(
                    text: suppressed.text, expiresAt: .now + SpeechEchoFilter.tailWindow
                )
            }
        }
        speech?.stop()
        speech = nil
    }

    func stopEverything() {
        stopSpeaking()
        endTalk()
        talk.recorder.cancel()
        draft.cancel()
        commands.clear()
        if filing?.stopAfterCurrentFile() != true { cancel(.stopped) }
    }

    func emergencyHalt() {
        stopEverything()
        talk.notice = .ended(.halted)
    }

    @discardableResult
    func handleHardwareEscape(at now: ContinuousClock.Instant = .now) -> Bool {
        guard isListening || isBusy || !remaining.isEmpty || readingAnswer || talk.recorder.isRecording else {
            talk.doubleEscape.reset()
            return false
        }
        guard talk.doubleEscape.registerPress(at: now) else { return false }
        emergencyHalt()
        return true
    }
}

extension DesktopAsk {
    func takeoverHandler(on mac: HostSessionController) -> (@MainActor (Int64) -> Void)? {
        guard let request, currentMode == .review || currentMode == .menus || currentMode == .plan else { return nil }
        switch phase {
        case .share, .tool, .text, .review, .scroll, .looking, .acting: break
        default: guard canPause || !remaining.isEmpty else { return nil }
        }
        return { [weak self, weak mac, weak request, phase] source in
            guard source == 0, let self, let mac, let request,
                  self.request === request, self.phase == phase else { return }
            self.commands.clear()
            let link = mac.ask.services.link
            if link.isPending {
                link.clearTargets()
                self.cancel(.changed)
            } else if self.canPause {
                self.pause(on: mac, takeover: true)
            } else {
                self.cancel(.changed)
            }
        }
    }

    func pause(on mac: HostSessionController, takeover: Bool = false) {
        guard canPause, let current = request, canContinue(current, on: mac) else { return }
        current.stop.set()
        request = nil
        typed = ""
        phase = .paused(current.deadline, takeover: takeover)
    }

    var canReplace: Bool {
        mode == .review && currentMode == .review && (canPause || isPaused)
    }

    func beginReplacement(on mac: HostSessionController) {
        guard canReplace, !mac.ask.services.link.isPending else { return }
        if !isPaused { pause(on: mac) }
        guard case let .paused(deadline, _) = phase, let planFront else { return }
        if let end = refusal(for: planFront, on: mac, until: deadline) { return finish(end) }
        commands.clear()
        if replacement == nil { replacement = "" }
    }

    func startReplacement(on mac: HostSessionController, trusted: Bool = false) async {
        guard canReplace, !mac.ask.services.link.isPending,
              case let .paused(deadline, _) = phase, let planFront, let replacement else { return }
        if let end = refusal(for: planFront, on: mac, until: deadline) { return finish(end) }
        guard !replacement.allSatisfy(\.isWhitespace), (try? DesktopPlan.make(replacement)) != nil else { return }
        reopen(at: planFront)
        replaceWords(replacement)
        await find(on: mac, trusted: trusted)
    }

    func resume(on mac: HostSessionController) async {
        guard case let .paused(deadline, _) = phase, let planFront else { return }
        if let end = refusal(for: planFront, on: mac, until: deadline) { return finish(end) }
        if talk.isUndoing || talk.pendingUndoCommit {
            let trusted = talk.isTrusted
            phase = .idle
            talk.isUndoing = false
            talk.pendingUndoCommit = false
            await undoLastAction(on: mac, trusted: trusted)
            return
        }
        talk.repeatStep()
        await start(words, on: mac)
    }
}

extension DesktopAsk {
    var canContinueAnswer: Bool {
        guard !remaining.isEmpty, mode == .review, request?.visualSearch == false else { return false }
        switch (currentMode, phase) {
        case (.read, .reading):
            if case .answer = explanation { return true }
            if case .location(_, .some) = explanation { return true }
            return explanation == nil
        case (.explore, .choose), (.explore, .show): return request?.look?.reading.isQuestion == false
        default: return false
        }
    }

    func verifyAnswer(on mac: HostSessionController) async -> Bool {
        guard canContinueAnswer, let request, canContinue(request, on: mac) else { return false }
        let previous = phase
        phase = .looking
        let valid: Bool
        if case let .reading(reading) = previous, let scan = request.inspection {
            let allowed = request.permission(on: mac, image: reading.isImage)
            valid = await Task.detached { scan.isCurrent(while: allowed) }.value
        } else if let answerWindow, case let .read(now) = await mac.accessibilityReader.readScreen(
            request.front, includeWindowTitle: true
        ) {
            valid = now.window == answerWindow
        } else {
            valid = false
        }
        guard canContinue(request, on: mac) else { return false }
        let preferences = mac.ask.services.preferences
        guard valid, mode == .review, !mac.ask.services.assistant.showOnly, !mac.ask.services.link.isPending,
              !preferences.guideOnly(request.front.app.bundleID.value) else {
            finish(.changed)
            return false
        }
        return true
    }

    func verifyResult(on mac: HostSessionController) async -> Bool {
        guard let request, !mac.ask.services.assistant.showOnly, !mac.ask.services.link.isPending,
              currentMode == .review, canContinue(request, on: mac) else { return false }
        let allowed = request.permission(on: mac)
        let valid: Bool
        switch phase {
        case let .window(move, true):
            phase = .looking
            let positioned = await Task.detached {
                allowed() && move.isCurrent(restoring: true) && allowed()
            }.value
            valid = positioned && move.areas == mac.windows.displays.areas()
        case .files:
            guard case let .moved(receipt, nil) = filing?.stage, receipt.complete else { return false }
            phase = .looking
            valid = await Task.detached {
                allowed() && (try? receipt.verifyUndo()) != nil && allowed()
            }.value
        default: return false
        }
        guard canContinue(request, on: mac) else { return false }
        guard valid else {
            let filesChanged = filing != nil
            finish(.changed)
            if filesChanged { feedback = .filesChanged }
            return false
        }
        return true
    }

    func reviseFiles(on mac: HostSessionController) {
        guard let filing, let request, canContinue(request, on: mac) else { return }
        switch filing.stage {
        case .failed, .source, .preview: break
        default: return
        }
        let revised = ([request.words] + remaining.map(\.value)).joined(separator: "; ")
        reopen(at: request.front)
        words = revised
    }

    func revise(on mac: HostSessionController) {
        guard let current = request, !mac.ask.services.link.isPending, canContinue(current, on: mac) else { return }
        switch phase {
        case let .review(control, .type(value), method):
            typed = value
            phase = .text(control, method)
            return
        case .review, .choose(_, .model), .show(_, .model): break
        case .menuReview, .bringForward, .focus, .scroll, .site, .window(_, false): guard canChange else { return }
        case .choose where current.browsingControls: break
        default: return
        }
        let revised = unfinishedRequest(first: retrying ?? current.words)
        reopen(at: current.front)
        restore(revised, retry: false)
    }
}

extension DesktopAsk {
    struct UnfinishedRequest {
        let steps: [String]
        let series: GoalSeries?
    }

    func unfinishedRequest(first: String) -> UnfinishedRequest {
        if let goals, currentMode == .plan {
            return UnfinishedRequest(steps: [goals.editable], series: nil)
        }
        let here = remaining.dropLast(goals?.later.count ?? 0)
        return UnfinishedRequest(steps: [first] + here.map(\.value), series: goals)
    }

    func reopen(at front: FrontApp) {
        let isFromPhone = talk.isHeardByPhone
        reset()
        talk.phoneDraft = isFromPhone ? .returning(except: talk.handWords) : .none
        draftFront = front
        talk.drafted = talk.planned
    }

    func restore(_ draft: UnfinishedRequest, retry: Bool) {
        if let series = draft.series, !retry {
            mode = .plan
            words = (draft.steps + series.later.map(\.value)).joined(separator: " then ")
        } else {
            goals = draft.series
            words = draft.steps.joined(separator: "; ")
        }
    }

    func retrySteps(on mac: HostSessionController) -> AskText? {
        edit(on: mac, retry: true)
        guard draftFront != nil, let plan = try? preview.get(), let first = plan.steps.first else { return nil }
        remaining = plan.steps.dropFirst()
        if let goals { remaining.append(contentsOf: goals.later) }
        beginRetry(total: remaining.count + 1)
        return first
    }
}

extension PreparedWindowMove {
    var alreadyInPlace: Bool { original == proposed }
}
