import Commander
import CoreProtocol
import NetworkAdapters

enum WordLineAdmission: Equatable {
    struct Facts {
        var isAskOn = true
        var hasSession = false
        var block: InputBlockReason?
        var toolWaits = false
        var hasOpenWork = false
    }

    enum Obstacle: Equatable {
        case block(InputBlockReason)
        case tool
        case work
    }

    case open
    case asks
    case refused(MacEar.End, Obstacle?)

    init(_ facts: Facts) {
        self = switch facts.block {
        case _ where facts.hasSession: .refused(.controlled, nil)
        case .screenLocked: .refused(.locked, nil)
        case .passwordField: .refused(.passwordField, nil)
        case .viewOnly: .refused(.viewOnly, nil)
        case _ where !facts.isAskOn: .asks
        case let reason?: .refused(.lookAtMac, .block(reason))
        case nil where facts.toolWaits: .refused(.lookAtMac, .tool)
        case nil where facts.hasOpenWork: .refused(.lookAtMac, .work)
        case nil: .open
        }
    }
}

extension DesktopAsk {
    private var hasOpenWork: Bool {
        !takesNewRequest || holdsEar || draft.isRecording || commands.isRecording || isHearing
            || talk.recorder.isActive || canEdit && !talk.isPhoneRequest
    }

    func wordLineFacts(on mac: HostSessionController, isTalking: Bool) -> WordLineAdmission.Facts {
        WordLineAdmission.Facts(
            isAskOn: mac.ask.isOn,
            hasSession: mac.activeSessionID != nil,
            block: mac.currentInputBlock,
            toolWaits: !isTalking && mac.ask.services.link.isPending,
            hasOpenWork: !isTalking && hasOpenWork
        )
    }

    func beginTalk(with ear: PhoneEar, on mac: HostSessionController) -> Bool {
        endTalk(halts: false)
        draft.clear()
        commands.clear()
        if phase != .idle { reset() }
        talk.halts += 1
        talk.earFront = nil
        talk.hearPhone(ear.name) { [weak ear] end in ear?.end(end) }
        beginTalk(on: mac) { _ in PhoneEarInput(ear: ear) }
        guard talk.isOn else {
            talk.leavePhone(telling: .lookAtMac)
            return false
        }
        mac.ask.services.panel.show(mac, takesKeys: false)
        return true
    }

    func shownToThePhone(on mac: HostSessionController) -> MacEar.Show {
        if mac.ask.services.link.isPending { return .lookAtMac }
        return switch stage {
        case .thinking, .acting: .working
        case .review, .held: .lookAtMac
        case .off, .starting, .asking, .listening, .hearing, .speaking: .listening
        }
    }

    func phoneLeft(_ name: String, isFinishing: Bool, next words: String = "", on mac: HostSessionController) {
        guard talk.phone != nil else { return }
        talk.hasPhoneMicrophone = false
        if !words.isEmpty { takeNext(words, on: mac) }
        if isFinishing {
            talk.closingSince = .now
            Task { await talk.ear.stop() }
            return
        }
        endTalk(halts: false)
        guard words.isEmpty else { return }
        talk.notice = .ended(.phoneLeft(name, way: mac.ask.services.preferences.wayAfterPhone))
    }

    private func takeNext(_ words: String, on mac: HostSessionController) {
        let (halts, limit) = (talk.halts, ContinuousClock.now + DesktopTalk.longestFinish)
        Task {
            while talk.ear.isRecording || talk.waiting > 0 || holdsEar || phase == .looking, limit > .now {
                guard await (try? Task.sleep(for: .milliseconds(40))) != nil else { return }
            }
            guard talk.halts == halts, !holdsEar else { return }
            let next = Self.withoutFillers(words)
            await take(utterance: isNextStep(next, on: mac) ? "and then, " + next : next, on: mac, byPhone: true)
        }
    }

    func explain(_ obstacle: WordLineAdmission.Obstacle, on mac: HostSessionController) {
        mac.ask.services.panel.show(mac, takesKeys: false)
        talk.notice = switch obstacle {
        case let .block(reason): .blocked(DesktopTarget.Block(reason))
        case .tool: .toolWaits
        case .work: .afterStep
        }
    }
}

extension DesktopPreferences {
    var wayAfterPhone: DesktopWayOut? {
        let choices = microphoneChoices
        let saved = input.isEmpty ? choices.automaticDevice : choices.mac.first { $0.id == input }
        if let saved, !saved.isPhone { return .talk("Use This Mac’s Microphone") }
        let other = choices.mac.first { $0.id == choices.automaticDevice?.id } ?? choices.mac.first
        return other.map { .microphone($0) }
    }
}

extension HostSessionController {
    private static let longestSessionEnd = Duration.seconds(2)

    func wordLineFacts(isTalking: Bool) -> WordLineAdmission.Facts {
        ask.services.desktop.wordLineFacts(on: self, isTalking: isTalking)
    }

    func takeWordLines(of arbiter: HostSessionArbiter) async {
        await arbiter.setWordLineHandler { [weak self] open in
            await self?.takeWords(from: open)
        }
    }

    func takeWords(from open: HostWordLine) async {
        let end = ContinuousClock.now + Self.longestSessionEnd
        while activeSessionID != nil, activePeerPublicKey == open.peerPublicKey, end > .now {
            guard await (try? Task.sleep(for: .milliseconds(20))) != nil else { return }
        }
        let name = pairedPeers.first { (try? $0.noisePublicKey()) == open.peerPublicKey }?.name ?? "Your iPhone"
        await ask.services.phones.take(PhoneEar(name: name, line: open.line), on: self)
    }
}
