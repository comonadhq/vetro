import AccessibilityReader
import AskEngine
import CoreGraphics
import CoreProtocol
import Foundation
import Observation

private extension AskEnd {
    var isNoAnswer: Bool {
        [
            .nothingFound, .unclear, .modelRefused, .modelNotReady, .modelTurnedOff, .modelNotOnThisMac, .otherLanguage
        ].contains(self)
    }
}

extension DesktopAsk {
    func reviewRequest(_ next: Request, on mac: HostSessionController) async {
        if let layout { return await reviewLayoutStep(next, layout: layout, on: mac) }
        let front = next.front
        if await chooseWindow(next, on: mac) { return }
        if await navigate(next, on: mac) { return }
        if let adjustment = WindowAdjustment(request: next.words) {
            await position(adjustment, for: next, on: mac)
            return
        }
        if let intent = FilingRequest(next.words) {
            await beginFiling(intent, for: next, on: mac)
            return
        }
        if next.words.firstMatch(of: /^(?:switch to|open) [^"“]+$/.ignoresCase()) != nil,
           AskFinder.requestsCalendarView(next.words) {
            await readControls(next, on: mac)
            return
        }
        switch mac.ask.services.applications.resolve(next.words, from: front) {
        case let .destination(app):
            guard mac.ask.services.preferences.permits(app.identifier) else { return finish(.protectedApp) }
            phase = .bringForward(app)
        case .alreadyActive: finish(.alreadySet)
        case .unavailable: finish(.nothingFound)
        case .unrelated: await readControls(next, on: mac)
        }
    }

    func position(_ adjustment: WindowAdjustment, for next: Request, on mac: HostSessionController) async {
        let front = next.front
        var move = await next.preview(adjustment, on: mac)
        if layout != nil {
            for delay in Request.readinessDelays {
                guard move == nil else { break }
                guard canContinue(next, on: mac) else { return }
                try? await Task.sleep(for: .milliseconds(delay))
                guard canContinue(next, on: mac) else { return }
                move = await next.preview(adjustment, on: mac)
            }
        }
        guard canContinue(next, on: mac) else { return }
        guard let move else { return finish(.noWindow) }
        if move.alreadyInPlace, remaining.isEmpty { return finish(.alreadySet) }
        appIcon = WindowAppIcon.source(processID: front.processID, bundleID: front.app.bundleID.value)
        phase = .window(move, restore: move.alreadyInPlace)
    }

    func readControls(_ next: Request, on mac: HostSessionController) async {
        let front = next.front
        let labels = currentMode != .explore && mac.ask.services.assistant.readsButtons
        let answer = await next.read(on: mac, retry: number > 1 || retryCount > 0, labels: labels)
        guard canContinue(next, on: mac) else { return }
        switch answer {
        case let .refused(end):
            if retrying == nil, end == .noWindow, canCheckMenu(next),
               await searchMenus(next, on: mac, direct: true, fallback: true) { return }
            if end == .noWindow, await proposeAppPlan(next, seeing: nil, on: mac) { return }
            finish(end)
        case let .read(look):
            if currentMode == .explore, !remaining.isEmpty {
                guard let window = look.window, answerWindow == nil || answerWindow == window else {
                    return finish(.changed)
                }
                answerWindow = window
            }
            next.look = look
            appIcon = WindowAppIcon.source(processID: front.processID, bundleID: front.app.bundleID.value)
            if currentMode == .review || currentMode == .show, !mac.ask.services.link.isPending, retrying == nil {
                next.pageOffer = await mac.accessibilityReader.pageControls(
                    in: look, of: front, while: next.permission(on: mac)
                )
                guard canContinue(next, on: mac) else { return }
            }
            await resolve(next, in: look, on: mac)
            speakReply(for: next, on: mac)
        }
    }

    func findPageControls(on mac: HostSessionController) async {
        guard canEdit, let pageOffer, let planFront, !mac.ask.services.link.isPending,
              availableTarget(on: mac) == planFront else { return }
        let original = currentMode
        guard let first = retrySteps(on: mac), draftFront == planFront else { return }
        draftFront = nil
        currentMode = original
        words = first.value
        let next = Request(planFront, words: first.value)
        request = next
        self.planFront = planFront
        phase = .looking
        guard canContinue(next, on: mac) else { return }
        watchForChanges(on: mac, until: next.deadline)
        let result = await mac.accessibilityReader.readPage(pageOffer, while: next.permission(on: mac))
        guard canContinue(next, on: mac) else { return }
        guard !mac.ask.services.link.isPending else { return finish(.changed) }
        switch result {
        case let .read(look):
            next.look = look
            if handleSequence(next, in: look, on: mac) { return }
            let answer = await AskFinder(model: skillModel(on: mac)).find(next.words, in: look.reading)
            guard canContinue(next, on: mac) else { return }
            showMatch(answer, on: mac)
        case let .refused(end):
            finish(end)
            if end == .unconfirmed { feedback = .pageAccess }
        }
    }

    private func resolve(_ next: Request, in look: ScreenLook, on mac: HostSessionController) async {
        if retrying != nil {
            guard let button = look.revealButton, button.name == next.words else { return finish(.nothingFound) }
            phase = .review(button, .press, .exactName)
            return
        }
        if await pointedControl(next, in: look, on: mac) { return }
        talk.clearGrounding()
        if currentMode == .explore {
            let visible = look.locatedControls
            guard !visible.isEmpty else { return finish(.nothingFound) }
            phase = .choose(visible, .exactName)
            return
        }
        if currentMode == .review,
           let move = next.words.wholeMatch(of: /scroll (up|down) (?:near|by|in) (.+)/.ignoresCase()) {
            let matches = look.locatedControls
                .filter { $0.name.localizedCaseInsensitiveCompare(String(move.2)) == .orderedSame }
            guard matches.count == 1, let item = matches.first else { return finish(.unclear) }
            await proposeScroll(down: move.1.lowercased() == "down", near: item, in: look, request: next, on: mac)
            return
        }
        if requestRow(next, in: look) || handleSequence(next, in: look, on: mac) { return }
        if currentMode == .review, next.words == "Find", remaining.first?.value.hasSuffix(" into Find") == true,
           look.locatedControls.contains(where: { $0.kind == .field && $0.name.lowercased() == "find" }) {
            await skipVisibleFindField(on: mac)
            return
        }
        await matchControls(next, in: look, on: mac)
    }

    private func canCheckMenu(_ request: Request) -> Bool {
        currentMode == .review && menuQuery != nil && AskFinder.canNameButton(request.words)
            && !request.words.contains("?")
    }

    private func matchControls(_ next: Request, in look: ScreenLook, on mac: HostSessionController) async {
        var result = await AskFinder(model: nil, onlyExact: currentScope != nil).find(next.words, in: look.reading)
        var label = DesktopLabelFinding.nothing
        if result == .nothing {
            guard canContinue(next, on: mac) else { return }
            if !look.reading.isQuestion, canCheckMenu(next),
               await searchMenus(next, on: mac, direct: true, fallback: true) { return }
            label = await next.buttonLabel(in: look, on: mac)
            guard canContinue(next, on: mac) else { return }
            if case let .button(frame) = label {
                phase = .label(next.words, frame)
                return
            }
            if await proposeAppPlan(next, seeing: look, on: mac) { return }
            if let model = skillModel(on: mac) {
                result = await AskFinder(model: model).find(next.words, in: look.reading)
            }
        }
        guard canContinue(next, on: mac) else { return }
        if result == .nothing, currentMode == .review, remaining.isEmpty, let model = skillModel(on: mac),
           let route = await SuggestedRoute.propose(
               goal: next.words, in: look.reading, apps: talk.apps, model: model
           ) {
            guard canContinue(next, on: mac) else { return }
            phase = .suggestion(route)
            return
        }
        guard canContinue(next, on: mac) else { return }
        showMatch(result, on: mac)
        if label == .noPicture, case let .ended(end) = phase, end.isNoAnswer { talk.notice = .noPicture }
    }

    private func showMatch(_ result: AskFinding, on mac: HostSessionController) {
        switch result {
        case let .step(control, _, .model), let .needsText(control, .model):
            phase = .choose([control], .model)
        default:
            take(result, on: mac)
        }
    }

    private func beginFiling(_ intent: FilingRequest, for next: Request, on mac: HostSessionController) async {
        let front = next.front
        let inFront = mac.ask.services.applications.isFrontmost
        var selectedURLs: [URL]?
        if intent.isSelectedFiles {
            let selection = await takeFrozenFinderSelection(for: front, on: mac)
            guard canContinue(next, on: mac) else { return }
            switch selection {
            case let .files(urls):
                selectedURLs = urls
            case .tooMany:
                finish(.unclear)
                talk.notice = .missed(FilingProblem.tooMany.message)
                return
            case .unavailable:
                finish(.nothingFound)
                talk.notice = .missed("Select files in Finder first, then ask Vetro to move them.")
                return
            }
        }
        appIcon = WindowAppIcon.source(processID: front.processID, bundleID: front.app.bundleID.value)
        let session = DesktopFilingSession(
            intent,
            bundle: front.app.bundleID.value,
            allowed: { [stop = next.stop, until = next.deadline] in
                !stop.isSet && until > .now && !Task.isCancelled && inFront(front.processID)
            },
            current: { [weak self, weak next] host in
                guard let self, let next, self.phase == .files, !host.ask.services.assistant.showOnly else {
                    return false
                }
                return self.canContinue(next, on: host)
            }
        )
        filing = session
        phase = .files
        if let selectedURLs {
            await session.inspectSelected(selectedURLs, on: mac)
        }
    }
}
