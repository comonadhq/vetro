import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

extension DesktopAsk {
    func understand(
        on mac: HostSessionController,
        pending: CapabilityCall? = nil,
        keeping: [DesktopTalk.Planned] = []
    ) -> Bool {
        guard let front = mac.frontmostAppObserver.frontApp() else { return true }
        let said = words
        let drafted = talk.drafted.filter { $0.scope != nil }
        talk.forgetRequest()
        talk.notice = nil
        talk.conversation.forget(at: .now)
        let reader = Interpreter(apps: talk.apps, skills: mac.ask.services.skills.book)
        var splitSteps: [String] = []
        var splitRawChords: Set<Int> = []
        let reading = reader.read(
            said,
            after: talk.conversation.subject,
            front: FrontPlace(name: front.app.name, bundleID: front.app.bundleID.value),
            pending: pending,
            split: { text in
                guard let built = try? DesktopPlan.makeWithChords(text) else { return nil }
                splitSteps = built.plan.steps.map(\.value)
                splitRawChords = built.rawChords
                return splitSteps
            }
        )
        switch reading {
        case let .words(steps, run):
            let plain = (try? DesktopPlan.make(said).steps.map(\.value)) ?? [said]
            let all = steps + keeping.map(\.words)
            if talk.isHeardByPhone { talk.rememberPhone(all.joined(separator: " ")) }
            if all != plain {
                words = all.joined(separator: "; ")
                talk.understood = all.map { CapabilityCall($0, apps: talk.apps)?.title ?? $0 }
            }
            talk.pendingRawChordSteps = Self.preservedRawChords(
                splitSteps: splitSteps, splitRawChords: splitRawChords, steps: steps, keeping: keeping
            )
            let planned = (run?.steps.map(DesktopTalk.Planned.init) ?? steps.enumerated().map { offset, step in
                var item = drafted.first { $0.words == step } ?? DesktopTalk.Planned(said: step)
                item.isRawChord = talk.pendingRawChordSteps.contains(offset + 1)
                return item
            }) + keeping
            if planned.contains(where: { $0.scope != nil }) {
                talk.planned = planned
                words = all.joined(separator: "; ")
            }
            talk.conversation.hear(
                said,
                as: talk.understood.isEmpty ? nil : talk.understood.joined(separator: ", "),
                in: front.app.name,
                at: .now
            )
            talk.watchSecurityBoundaries(on: mac)
            return true
        case .restore:
            talk.conversation.hear(said, as: nil, in: front.app.name, at: .now)
            offerRestore(from: front, on: mac)
            return false
        case let .unclear(question):
            talk.conversation.hear(said, as: nil, in: front.app.name, at: .now)
            finish(.unclear)
            talk.notice = .question(question)
            return false
        }
    }

    static func preservedRawChords(
        splitSteps: [String], splitRawChords: Set<Int>, steps: [String], keeping: [DesktopTalk.Planned]
    ) -> Set<Int> {
        var result: Set<Int> = []
        if !splitRawChords.isEmpty {
            if steps.count == splitSteps.count {
                result.formUnion(splitRawChords)
            } else {
                let chordValues = Set(splitRawChords.compactMap {
                    splitSteps.indices.contains($0 - 1) ? splitSteps[$0 - 1] : nil
                })
                for (offset, step) in steps.enumerated() where chordValues.contains(step) {
                    result.insert(offset + 1)
                }
            }
        }
        for (offset, item) in keeping.enumerated() where item.isRawChord {
            result.insert(steps.count + offset + 1)
        }
        return result
    }

    private func offerRestore(from front: FrontApp, on mac: HostSessionController) {
        guard !mac.ask.services.assistant.showOnly else {
            finish(.nothingFound)
            talk.notice = .missed(DesktopPreferences.noWayBack)
            return
        }
        guard let move = talk.lastMove, refusal(for: front, on: mac, until: .now + .seconds(1)) == nil else {
            finish(.nothingFound)
            talk.notice = .missed("That window can’t go back. Move it yourself.")
            return
        }
        beginLinked(Request(front, words: words), on: mac, preservingVoiceOrigin: true)
        phase = .window(move, restore: true)
    }

    func title(of step: AskText) -> String {
        CapabilityCall(step.value, apps: talk.apps)?.title ?? step.value
    }

    func noteStep(_ request: Request, control: ScreenControl? = nil, action: AskAction? = nil) {
        let call: CapabilityCall? = switch (control, action) {
        case let (control?, .type(text)): .type(text, field: control.name)
        case let (control?, .turnOn): .turn(control.name, on: true)
        case let (control?, .turnOff): .turn(control.name, on: false)
        case let (control?, _): .press(control.name)
        default: CapabilityCall(request.words, apps: talk.apps)
        }
        if let call { talk.conversation.finish(call) }
    }

    func noteEnd(_ end: AskEnd) {
        guard remaining.isEmpty else { return }
        let result: Conversation.Result = switch end {
        case .done: feedback == .unchanged ? .unconfirmed : .done
        case .alreadySet: .done
        case .unconfirmed: .unconfirmed
        case .stopped: .stopped
        default: .missed
        }
        talk.conversation.end(result)
        if case .blocked = end { talk.forgetAll() }
        if end == .turnedOff || end == .otherRequestOpen { talk.forgetAll() }
    }

    var pendingCall: CapabilityCall? {
        switch phase {
        case let .review(control, .press, _): .press(control.name)
        case let .review(control, .turnOn, _): .turn(control.name, on: true)
        case let .review(control, .turnOff, _): .turn(control.name, on: false)
        case let .review(control, .type(text), _): .type(text, field: control.name)
        case let .menuReview(row): .menu(row.command.title)
        case let .bringForward(app): .openApp(app.name)
        case let .focus(window): .focusWindow(window.title)
        case let .show(control, _): .locate(control.name)
        case .window(_, false), .scroll, .site: request.flatMap { CapabilityCall($0.words, apps: talk.apps) }
        case .paused: CapabilityCall(words, apps: talk.apps)
        default: nil
        }
    }

    var laterSteps: [DesktopTalk.Planned] {
        if talk.planned.count > remaining.count { return Array(talk.planned.suffix(remaining.count)) }
        return remaining.enumerated().map { offset, step in
            DesktopTalk.Planned(said: step.value, isRawChord: rawChordSteps.contains(number + 1 + offset))
        }
    }

    func skillModel(on mac: HostSessionController) -> (any AskModel)? {
        currentScope == nil ? mac.ask.services.model : nil
    }

    private var currentStep: DesktopTalk.Planned? {
        let later = correction.map { $0.steps.count - 1 } ?? remaining.count
        let index = talk.planned.count - 1 - later
        return talk.planned.indices.contains(index) ? talk.planned[index] : nil
    }

    var currentScope: SkillScope? { currentStep?.scope }

    func skillAllows(_ capability: Capability) -> Bool {
        currentScope?.capabilities.contains(capability) != false
    }

    func isOutOfScope(_ step: String, in app: String) -> Bool {
        guard !talk.planned.isEmpty else { return false }
        guard let planned = currentStep else { return true }
        guard let scope = planned.scope else { return false }
        if retrying != nil { return !scope.apps.contains(app) }
        guard planned.words == step, let capability = planned.capability else { return true }
        return !scope.permits(capability, in: app)
    }

    func stopOutsideSkill() {
        finish(.changed)
        talk.notice = .missed("This step is outside the apps or the permissions of its skill.")
    }

    @discardableResult
    func keepsSkillLimits() -> Bool {
        guard let scope = currentScope, let app = request?.front.app.bundleID.value,
              !phase.isWithin(scope, in: app) else { return true }
        stopOutsideSkill()
        return false
    }
}

extension DesktopAsk.Phase {
    fileprivate func isWithin(_ scope: SkillScope, in app: String) -> Bool {
        switch self {
        case let .bringForward(target): scope.permits(.openApp, in: app) && scope.apps.contains(target.identifier ?? "")
        case let .site(site): scope.permits(.openSite, in: app) && scope.sites.contains(site.url.host() ?? "")
        case .files, .share, .suggestion, .tool: false
        default: need.map { scope.permits($0, in: app) } ?? true
        }
    }

    private var need: Capability? {
        switch self {
        case .review(_, .press, _), .label: .press
        case .review(_, .turnOn, _), .review(_, .turnOff, _): .turnSwitch
        case .review(_, .type, _), .text: .typeText
        case .menus, .menuReview: .runMenu
        case .focus, .windows: .focusWindow
        case .window: .placeWindow
        case .scroll: .scroll
        case .readConsent, .reading, .rowConsent: .readWindow
        default: nil
        }
    }
}

extension DesktopAsk {
    func approveByHand(
        _ hand: DesktopHand,
        shown card: ContinuousClock.Instant? = nil,
        on mac: HostSessionController,
        _ action: @MainActor (HostSessionController) async -> Void
    ) async {
        guard hand.source != .program else {
            talk.notice = .notByHand
            return
        }
        guard card == nil || card == talk.changedAt, talk.isRested(),
              !mac.ask.services.assistant.showOnly else { return }
        talk.notice = nil
        await action(mac)
    }

    func takeReturn(_ hand: DesktopHand, isHeld: Bool, on mac: HostSessionController) -> Bool {
        guard awaitsApproval, !mac.ask.services.link.isPending else { return false }
        let card = talk.changedAt
        if !isHeld { Task { await approveByHand(hand, shown: card, on: mac, approveShown) } }
        return true
    }

    var awaitsApproval: Bool {
        switch phase {
        case .review(_, .type(""), _): false
        case .review, .menuReview, .bringForward, .focus, .scroll, .site: currentMode != .show
        case let .window(move, restore): !restore && !move.alreadyInPlace
        default: false
        }
    }

    func approveShown(on mac: HostSessionController) async {
        switch phase {
        case .review: await approve(on: mac)
        case .menuReview: await approveMenu(on: mac)
        case .bringForward: await approveAppChange(on: mac)
        case let .focus(window): await focusWindow(window, on: mac)
        case let .window(move, false): await placeWindow(move, restore: false, on: mac)
        case .scroll: await approveScroll(on: mac)
        case .site: await approveSite(on: mac)
        default: break
        }
    }
}
