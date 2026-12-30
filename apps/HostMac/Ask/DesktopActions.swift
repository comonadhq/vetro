import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

extension DesktopAsk {
    func choose(_ control: ScreenControl, on mac: HostSessionController) {
        guard case let .choose(choices, method) = phase, choices.contains(control),
              let request, let look = request.look, canContinue(request, on: mac) else { return }
        if currentMode == .explore {
            phase = .show(control, method)
            return
        }
        take(AskFinder(model: nil).finish(request.words, with: control, method: method, in: look.reading), on: mac)
    }

    func reviewText(on mac: HostSessionController) {
        guard case let .text(control, method) = phase, let request, canContinue(request, on: mac),
              !typed.isEmpty, typed.utf8.count <= AskWireLimits.maxTypedBytes else { return }
        take(.step(control, .type(typed), method), on: mac)
    }

    var reviewedText: String {
        if case let .review(_, .type(text), _) = phase { text } else { "" }
    }

    func retype(_ text: String) {
        guard case let .review(control, .type(old), method) = phase, text != old,
              text.utf8.count <= AskWireLimits.maxTypedBytes else { return }
        phase = .review(control, .type(text), method)
    }

    func chooseWindow(_ next: Request, on mac: HostSessionController) async -> Bool {
        let pattern = /(?:switch to|focus|choose) (?:the )?window (?:named |called )?(.+)/
        let match = next.words.wholeMatch(of: pattern.ignoresCase())
        let all = [DesktopPlan.chooseWindow.lowercased(), "switch windows", "show other windows", "choose window"]
        guard match != nil || all.contains(next.words.lowercased()) else { return false }
        let choices = await mac.accessibilityReader.otherWindows(
            of: next.front, while: next.permission(on: mac)
        )
        guard canContinue(next, on: mac) else { return true }
        if let match {
            let title = match.1.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
            let candidates = choices.enumerated().map { index, item in
                NamedTargetCandidate(id: "\(index)", title: item.title, subtitle: next.front.app.name, kind: .window)
            }
            switch NamedTargetResolver.resolve(
                query: title,
                candidates: candidates,
                limit: max(candidates.count, 6)
            ) {
            case let .unique(picked):
                if let idx = Int(picked.id), choices.indices.contains(idx) { phase = .focus(choices[idx]) }
            case let .ambiguous(tied), let .incomplete(tied):
                let matched = tied.compactMap { Int($0.id) }.filter { choices.indices.contains($0) }.map { choices[$0] }
                phase = .windows(matched)
            case .none:
                phase = .windows([])
            }
        } else {
            phase = .windows(choices)
        }
        return true
    }

    func reviewWindow(_ choice: PreparedWindowFocus, on mac: HostSessionController) {
        guard case let .windows(items) = phase, items.contains(choice), let request,
              canContinue(request, on: mac) else { return }
        phase = .focus(choice)
    }

    func focusWindow(_ choice: PreparedWindowFocus, on mac: HostSessionController) async {
        guard phase == .focus(choice), currentMode == .review, let request, !mac.ask.services.link.isPending,
              !mac.ask.services.assistant.showOnly, canContinue(request, on: mac) else { return }
        phase = .acting
        let valid = request.permission(on: mac)
        let result = await mac.inputEngine.performLocalAction(
            in: request.front.app.bundleID.value,
            while: valid,
            unless: { choice.isCurrent(while: valid) ? nil : .changed },
            { choice.apply(while: valid) }
        )
        let confirmed = result == .done ? await choice.confirmed(while: valid) : false
        await mac.accessibilityReader.invalidateScreenCache()
        mac.ask.services.preferences.activity.record(.focus, confirmed ? .confirmed : .check)
        guard canContinue(request, on: mac) else { return }
        guard confirmed else { return finish(result == .done ? .unconfirmed : result) }
        feedback = .focused
        talk.conversation.finish(.focusWindow(choice.title))
        finish(.done, focusedWindow: choice)
        await continueIfRequested(on: mac)
    }

    func skipVisibleFindField(on mac: HostSessionController) async {
        guard let first = remaining.first else { return }
        request?.stop.set()
        remaining = remaining.dropFirst()
        number += 1
        await start(first.value, on: mac)
    }

    func beginRetry(total: Int) {
        number = 1
        self.total = total
    }

    func lengthen(by steps: Int) {
        total += steps
    }

    func beginLinked(_ request: Request, on mac: HostSessionController, preservingVoiceOrigin: Bool = false) {
        let origin = (talk.isFromVoice, talk.isSpeakerVerified)
        reset()
        if preservingVoiceOrigin {
            (talk.isFromVoice, talk.isSpeakerVerified) = origin
        }
        talk.planned = []
        currentMode = .review
        number = 1
        total = 1
        self.request = request
        planFront = request.front
        words = request.words
        phase = .looking
        watchForChanges(on: mac, until: request.deadline)
    }

    func edit(on mac: HostSessionController, retry: Bool = false) {
        guard canEdit, let correction, let planFront, mac.frontmostAppObserver.frontApp() == planFront,
              mac.currentInputBlock == nil, mac.activeSessionID == nil, mac.ask.isOn else { return reset() }
        reopen(at: planFront)
        restore(correction, retry: retry)
    }

    func beginApprovedStep() {
        phase = .acting
        confirmingStep = true
    }

    func watchForChanges(on mac: HostSessionController, until deadline: ContinuousClock.Instant) {
        watch?.cancel()
        watch = Task { [weak self, weak mac] in
            while await (try? Task.sleep(for: .milliseconds(250))) != nil {
                guard !Task.isCancelled, let self, let mac, let front = self.planFront else { return }
                if let end = self.refusal(for: front, on: mac, until: deadline) {
                    self.finish(end)
                    return
                }
                if let request = self.request, let scan = request.inspection, case let .reading(reading) = self.phase {
                    let valid = request.permission(on: mac, image: reading.isImage)
                    let current = await Task.detached { scan.isCurrent(while: valid) }.value
                    guard !Task.isCancelled else { return }
                    if self.request === request, case .reading = self.phase, !current {
                        self.finish(.changed)
                        return
                    }
                }
                if self.speech?.isSpeaking == false { self.stopSpeaking() }
            }
        }
    }
}

extension WindowAdjustment {
    init?(request: String) {
        let text = request.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ."))
            .replacing(/(?:this|the|the current|the front) window/, with: "window")
        let tile = /(?:move|put|tile|snap) window (?:on |to )?(?:the )?(left|right)(?: half| side)?/
        let screen = /[ ]on (?:display|screen) ([0-9]+)$/
        if text.wholeMatch(of: /cent(?:er|re) window/) != nil {
            self = .center
        } else if text.wholeMatch(of: /(?:fill|maximi[sz]e) window/) != nil {
            self = .fill
        } else if let half = text.wholeMatch(of: tile) {
            self = half.1 == "left" ? .left : .right
        } else if let target = text.firstMatch(of: screen), let number = Int(target.1),
                  let half = text[..<target.range.lowerBound].wholeMatch(of: tile) {
            self = .tile(half.1 == "left" ? .left : .right, display: number)
        } else if let screen = text.wholeMatch(of: /(?:move|put) window (?:on|to) (?:display|screen) ([0-9]+)/),
                  let number = Int(screen.1) {
            self = .display(number)
        } else {
            return nil
        }
    }
}

extension DesktopAsk.Request {
    enum MenuResult {
        case matches(MenuMatches)
        case refused(AskEnd)
    }

    func lookup(_ query: MenuSearchText, exact: Bool, on mac: HostSessionController) async -> MenuResult {
        switch await mac.accessibilityReader.searchMenus(for: query, in: front) {
        case let .found(found) where !found.rows.isEmpty && found.app == front.app:
            guard let matches = exact ? found.exactTitles(for: query) : found else { return .refused(.nothingFound) }
            return .matches(matches)
        case .found, .noMenus: return .refused(.nothingFound)
        case .accessNeeded: return .refused(.blocked(.accessibilityMissing))
        case let .inputBlocked(reason): return .refused(.blocked(reason))
        case .notResponding, nil: return .refused(.failed)
        }
    }

    func preview(_ adjustment: WindowAdjustment, on mac: HostSessionController) async -> PreparedWindowMove? {
        await mac.accessibilityReader.prepareWindowMove(
            adjustment,
            for: front,
            in: mac.windows.displays.areas(),
            using: mac.windows.port
        )
    }

    func move(_ proposal: PreparedWindowMove, restore: Bool, on mac: HostSessionController) async -> AskEnd {
        guard proposal.areas == mac.windows.displays.areas() else { return .changed }
        let permitted = allowed
        let result = await mac.inputEngine.performLocalAction(
            in: front.app.bundleID.value,
            while: permitted,
            unless: { proposal.isCurrent(restoring: restore) ? nil : .changed },
            { proposal.apply(restoring: restore, while: permitted) }
        )
        guard result == .done else { return result }
        guard await proposal.confirmed(restoring: restore), mac.windows.displays.areas() == proposal.areas else {
            return .unconfirmed
        }
        return .done
    }

    func submit(_ press: PreparedPress, on mac: HostSessionController) async -> AskEnd {
        await mac.inputEngine.performLocalAction(
            in: front.app.bundleID.value,
            while: allowed,
            unless: { press.refusal() == nil ? nil : .changed },
            {
                switch press.perform() {
                case .pressed: .done
                case .unconfirmed: .unconfirmed
                default: .failed
                }
            }
        )
    }

    func submit(_ press: PreparedAsk, on mac: HostSessionController) async -> AskEnd {
        let permitted = allowed
        let row = label
        let result = await mac.inputEngine.performLocalAction(
            in: front.app.bundleID.value,
            while: permitted,
            unless: {
                guard row?.isCurrent(while: permitted) != false else { return .changed }
                return press.localRefusal(while: permitted)
            },
            press.perform
        )
        return await press.confirmSwitch(result, while: permitted)
    }
}
