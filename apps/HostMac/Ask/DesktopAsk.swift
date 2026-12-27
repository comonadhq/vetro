import AccessibilityReader
import AskEngine
import CoreGraphics
import CoreProtocol
import Foundation
import Observation

@MainActor
@Observable
final class DesktopAsk {
    enum Phase: Equatable {
        case idle
        case looking
        case choose([ScreenControl], AskMethod)
        case text(ScreenControl, AskMethod)
        case review(ScreenControl, AskAction, AskMethod)
        case show(ScreenControl, AskMethod)
        case acting
        case ended(AskEnd)
    }

    private final class Request {
        let front: FrontApp
        let words: String
        let stop = StopMark()
        let deadline = ContinuousClock.now + .seconds(120)
        var look: ScreenLook?

        init(_ front: FrontApp, words: String) {
            self.front = front
            self.words = words
        }
    }

    private var request: Request?
    private var watch: Task<Void, Never>?
    private(set) var phase = Phase.idle
    private(set) var remaining: ArraySlice<AskText> = []
    private var planFront: FrontApp?
    var words = ""
    var typed = ""
    private(set) var appIcon: CGImage?
    var appName: String? { request?.front.app.name }
    var isBusy: Bool { request != nil }

    func frame(of control: ScreenControl) -> CGRect? {
        request?.look?.frame(of: control)
    }

    func find(on mac: HostSessionController) async {
        guard !isBusy else { return }
        guard let plan = try? AskPlan(words), let first = plan.steps.first else { return finish(.unclear) }
        remaining = plan.steps.dropFirst()
        await start(first, on: mac)
    }

    func next(on mac: HostSessionController) async {
        guard !isBusy, let step = remaining.first else { return }
        guard let planFront, mac.frontmostAppObserver.frontApp() == planFront else { return finish(.changed) }
        remaining = remaining.dropFirst()
        await start(step, on: mac)
    }

    private func start(_ step: AskText, on mac: HostSessionController) async {
        guard mac.ask.isOn else { return finish(.turnedOff) }
        guard let front = mac.frontmostAppObserver.frontApp() else { return finish(.noWindow) }
        planFront = front
        let text = step.value
        words = text
        let next = Request(front, words: text)
        request = next
        phase = .looking
        guard canContinue(next, on: mac) else { return }
        watchForChanges(on: mac, until: next.deadline)
        let answer = await mac.accessibilityReader.readScreen(front)
        guard canContinue(next, on: mac) else { return }
        switch answer {
        case let .refused(end):
            finish(end)
        case let .read(look):
            next.look = look
            appIcon = WindowAppIcon.source(processID: front.processID, bundleID: front.app.bundleID.value)
            let result = await AskFinder(model: mac.ask.services.model).find(text, in: look.reading)
            guard canContinue(next, on: mac) else { return }
            switch result {
            case let .step(control, _, .model), let .needsText(control, .model):
                phase = .choose([control], .model)
            default:
                take(result, on: mac)
            }
        }
    }

    private func watchForChanges(on mac: HostSessionController, until deadline: ContinuousClock.Instant) {
        watch?.cancel()
        watch = Task { [weak self, weak mac] in
            while await (try? Task.sleep(for: .milliseconds(250))) != nil {
                guard let self, let mac, let front = self.planFront else { return }
                if let end = self.refusal(for: front, on: mac, until: deadline) {
                    self.finish(end)
                    return
                }
            }
        }
    }

    func choose(_ control: ScreenControl, on mac: HostSessionController) {
        guard case let .choose(choices, method) = phase, choices.contains(control),
              let request, let look = request.look, canContinue(request, on: mac) else { return }
        take(AskFinder(model: nil).finish(request.words, with: control, method: method, in: look.reading), on: mac)
    }

    func reviewText(on mac: HostSessionController) {
        guard case let .text(control, method) = phase, let request, canContinue(request, on: mac),
              !typed.isEmpty, typed.utf8.count <= AskWireLimits.maxTypedBytes else { return }
        take(.step(control, .type(typed), method), on: mac)
    }

    func approve(on mac: HostSessionController) async {
        guard case let .review(control, action, _) = phase, let current = request, let look = current.look,
              canContinue(current, on: mac), !mac.ask.services.assistant.showOnly else { return }
        phase = .acting
        let preparation = await mac.accessibilityReader.prepare(action, on: control, of: look)
        guard canContinue(current, on: mac) else { return }
        switch preparation {
        case let .refused(end):
            finish(end)
        case let .ready(press):
            let allowed: @Sendable () -> Bool = { [stop = current.stop, deadline = current.deadline] in
                !stop.isSet && deadline > .now && !Task.isCancelled
            }
            let result = await mac.inputEngine.performLocalAction(
                in: current.front.app.bundleID.value,
                while: allowed,
                unless: { press.localRefusal(while: allowed) },
                press.perform
            )
            if request === current { finish(result) }
        }
    }

    func cancel(_ end: AskEnd = .stopped) {
        if request != nil || !remaining.isEmpty { finish(end) }
    }

    func reset() {
        cancel()
        words = ""
        typed = ""
        phase = .idle
    }

    private func take(_ finding: AskFinding, on mac: HostSessionController) {
        let show = mac.ask.services.assistant.showOnly
        switch finding {
        case let .step(control, action, method):
            phase = show ? .show(control, method) : .review(control, action, method)
        case let .needsText(control, method):
            phase = show ? .show(control, method) : .text(control, method)
        case let .choose(controls, method):
            phase = .choose(controls, method)
        case let .finger(control, method):
            phase = .show(control, method)
        default:
            finish(finding.plainEnd)
        }
    }

    private func canContinue(_ current: Request, on mac: HostSessionController) -> Bool {
        guard request === current else { return false }
        if let end = refusal(for: current.front, on: mac, until: current.deadline) {
            finish(end)
            return false
        }
        return true
    }

    private func refusal(
        for front: FrontApp,
        on mac: HostSessionController,
        until deadline: ContinuousClock.Instant
    ) -> AskEnd? {
        if !mac.ask.isOn { return .turnedOff }
        if mac.activeSessionID != nil || mac.ask.task != nil { return .otherRequestOpen }
        if request?.stop.isSet == true || Task.isCancelled || deadline <= .now { return .stopped }
        if let reason = mac.currentInputBlock { return .blocked(reason) }
        if !mac.accessibilityChecker.isAccessibilityTrusted()
            || !mac.accessibilityChecker.canControl(.app(bundleID: front.app.bundleID.value)) {
            return .blocked(.accessibilityMissing)
        }
        return mac.frontmostAppObserver.frontApp() == front ? nil : .changed
    }

    private func finish(_ end: AskEnd) {
        if end != .done, end != .alreadySet { remaining = [] }
        request?.stop.set()
        if remaining.isEmpty {
            planFront = nil
            watch?.cancel()
            watch = nil
        }
        request = nil
        appIcon = nil
        typed = ""
        words = ""
        phase = .ended(end)
    }
}
