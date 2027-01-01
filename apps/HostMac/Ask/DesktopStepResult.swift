import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

enum StepFeedback: Equatable {
    case pageAccess
    case changed, unchanged, typed, switched, scroll, manual, menu, browser, loaded, focused, filesChanged

    var status: String {
        switch self {
        case .pageAccess: "Check page access"
        case .filesChanged: "Files changed"
        case .menu: "Command sent"
        case .focused: "Window in front"
        case .loaded: "Page loaded"
        case .browser: "Opened in browser"
        case .changed: "Window changed"
        case .unchanged: "Check the result"
        case .typed: "Text added"
        case .switched: "Switch verified"
        case .scroll: "Scroll verified"
        case .manual: "Marked complete"
        }
    }

    var message: String {
        switch self {
        case .pageAccess: "Vetro couldn’t restore this app’s page access setting. Restart the app to reset it."
        case .filesChanged: FilingProblem.changed.message
        case .menu: "The app accepted the command. Check the result in the app."
        case .focused: "The selected window is now in front."
        case .loaded: "The browser reports that the requested address has loaded."
        case .browser: "The browser received the address. Check the page before continuing."
        case .changed: "The window changed. Check the result before continuing."
        case .unchanged: "No visible change confirmed. Check the app. Vetro won’t repeat the step."
        case .typed: "The field grew by the expected number of characters. Check the text in the app."
        case .switched: "The switch now has the requested setting."
        case .scroll: "The window reached the requested scroll position."
        case .manual: "You marked this step complete."
        }
    }
}

extension DesktopAsk.Request {
    static let readinessDelays = [90, 160, 300, 450]

    func read(on mac: HostSessionController, retry: Bool, labels: Bool) async -> ScreenAnswer {
        var answer = await mac.accessibilityReader.readScreen(
            front,
            includeUnnamedButtons: labels,
            includeWindowTitle: true
        )
        guard retry else { return answer }
        var document: ScreenLook.WindowReference?
        let (permitted, desktop) = (permission(on: mac), mac.ask.services.desktop)
        for delay in Self.readinessDelays + [0] {
            switch answer {
            case let .read(look):
                if look.reading.isQuestion { return document == nil ? answer : .refused(.changed) }
                guard let window = look.window else { return document == nil ? answer : .refused(.changed) }
                guard document == nil || document == window else { return .refused(.changed) }
                document = window
                if await hasTarget(in: look) { return answer }
            case .refused(.noWindow) where document == nil: break
            default: return answer
            }
            guard delay > 0 else { break }
            guard permitted(), await (try? desktop.waits.app(.milliseconds(delay))) != nil, permitted(),
                  desktop.canContinue(self, on: mac) else { return .refused(.changed) }
            answer = await mac.accessibilityReader.readScreen(
                front,
                includeUnnamedButtons: labels,
                includeWindowTitle: true
            )
        }
        return answer
    }

    private func hasTarget(in look: ScreenLook) async -> Bool {
        guard look.reading.isComplete, !look.reading.controls.isEmpty else { return false }
        if let field = NamedField(words) { return look.reading.controls.contains(where: field.matches) }
        if DesktopPlan.asksForField(words) { return look.reading.controls.contains { $0.kind == .field } }
        if let keys = CalculatorTask.keys(for: words, in: look) { return !keys.isEmpty }
        return await AskFinder(model: nil).find(words, in: look.reading) != .nothing
    }
}

extension DesktopAsk {
    var canLookFurther: Bool {
        canEdit && retryCount < 6 && currentMode == .review && explicitMenuName == nil
            && AskFinder.canNameButton(words) && skillAllows(.scroll)
    }

    func lookFurther(on mac: HostSessionController, expand: Bool = false) async {
        let title = expand ? revealTitle : "Scroll down"
        guard let title, canLookFurther, let planFront, let plan = try? preview.get(),
              !mac.ask.services.assistant.showOnly, mac.frontmostAppObserver.frontApp() == planFront else {
            return reset()
        }
        let attempt = retryCount + 1
        guard let first = retrySteps(on: mac), draftFront == planFront,
              plan.steps.first == first else { return reset() }
        retryCount = attempt
        retrying = first.value
        await start(title, on: mac)
    }

    var canCompleteManually: Bool {
        guard !remaining.isEmpty, currentMode == .review, retrying == nil else { return false }
        switch phase {
        case .paused, .label, .show: return true
        default: return false
        }
    }

    func completedManually(on mac: HostSessionController) {
        guard canCompleteManually, !mac.ask.services.link.isPending,
              !mac.ask.services.assistant.showOnly else { return }
        if case let .paused(deadline, _) = phase {
            guard let planFront else { return }
            if let end = refusal(for: planFront, on: mac, until: deadline) { return finish(end) }
        } else {
            guard let request, canContinue(request, on: mac) else { return }
        }
        feedback = .manual
        finish(.done)
    }

    func canOfferPress(_ control: ScreenControl, on mac: HostSessionController) -> Bool {
        guard currentMode == .review, request?.helpName == nil, request?.browsingControls == false, skillAllows(.press),
              case .show(control, .exactName) = phase,
              mac.ask.services.preferences.advanced, !mac.ask.services.assistant.showOnly,
              let reading = request?.look?.reading else { return false }
        return AskFinder.canReviewNativeButton(control, in: reading)
    }

    func offerPress(_ control: ScreenControl, on mac: HostSessionController) {
        guard canOfferPress(control, on: mac), let request, canContinue(request, on: mac) else { return }
        phase = .review(control, .press, .exactName)
    }

    private func checkPress(_ request: Request, on mac: HostSessionController) async -> Bool {
        feedback = request.look == nil && request.menu != nil ? .menu : .unchanged
        guard let before = request.look else { return false }
        let following = mac.ask.services.preferences.continuePlan && !mac.ask.services.link.isPending
            && request.menu == nil && retrying == nil && !remaining.isEmpty && before.window != nil
        var previous: ScreenLook?
        for delay in following ? [70, 120, 210, 300, 400] : [70, 120, 210] {
            guard await (try? waits.app(.milliseconds(delay))) != nil,
                  canContinue(request, on: mac) else { return false }
            let result = await mac.accessibilityReader.readScreen(request.front, includeWindowTitle: following)
            guard canContinue(request, on: mac) else { return false }
            guard case let .read(after) = result else {
                previous = nil
                continue
            }
            let changed = after.reading != before.reading
            feedback = changed ? .changed : .unchanged
            if !following, changed { break }
            guard following else { continue }
            guard after.window == before.window, !after.reading.isQuestion, !after.reading.hasWebContent,
                  let step = remaining.first?.value, step != request.words else { return false }
            if changed, let previous, await after.readyForNextPress(step, since: previous) { return true }
            previous = after
        }
        return false
    }

    func conclude(
        _ outcome: AskEnd, request: Request, action: AskAction, on mac: HostSessionController
    ) async {
        guard self.request === request else { return }
        guard outcome == .done else { return finish(outcome) }
        guard canContinue(request, on: mac) else { return }
        var nextPress = false
        switch action {
        case .turnOn, .turnOff: feedback = .switched
        case .type: feedback = .typed
        case .press:
            nextPress = await checkPress(request, on: mac)
            guard canContinue(request, on: mac) else { return }
        }
        if let target = retrying, action == .press {
            guard feedback == .changed else {
                finish(.nothingFound)
                feedback = .unchanged
                return
            }
            retrying = nil
            request.stop.set()
            await start(target, on: mac)
            return
        }
        let moved = feedback != .unchanged || request.look.map(CalculatorTask.isCalculator) == true
        let canAdvance = feedback == .typed || feedback == .switched || nextPress || runsUnasked(on: mac) && moved
        finish(.done)
        if canAdvance { await continueIfRequested(on: mac) }
    }

    func continueIfRequested(on mac: HostSessionController) async {
        let isRow = runsUnasked(on: mac)
        guard isRow ? !isHearing : mac.ask.services.preferences.continuePlan, !remaining.isEmpty,
              mac.ask.services.link.isPending == false, !Task.isCancelled else { return }
        await next(on: mac)
    }
}

extension ScreenLook {
    func readyForNextPress(_ words: String, since earlier: Self) async -> Bool {
        guard reading.isComplete, AskFinder.canNameButton(words),
              case let .step(item, .press, .exactName) = await AskFinder(model: nil).find(words, in: reading)
        else { return false }
        return matches(earlier, control: item)
    }

    var revealButton: ScreenControl? {
        let choices = locatedControls.filter {
            ["load more", "show more", "show more results", "load more results"].contains($0.name.lowercased())
                && AskFinder.canReviewNativeButton($0, in: reading)
        }
        return choices.count == 1 ? choices.first : nil
    }
}
