import AccessibilityReader
import AskEngine
import CoreGraphics
import CoreProtocol
import Foundation
import Observation

@MainActor
@Observable
final class DesktopAsk {
    var mode = Mode.review
    private(set) var number = 0
    private(set) var total = 0
    private(set) var canEdit = false
    var currentMode = Mode.review
    var request: Request?
    var filing: DesktopFilingSession?
    var watch: Task<Void, Never>?
    var replacement: String?
    private(set) var confirmingStep = false
    var phase = Phase.idle {
        didSet {
            confirmingStep = false
            replacement = nil
            missedCommand = false
            explanationTask?.cancel()
            explanationTask = nil
            explanation = nil
            stopSpeaking()
            picture.clear()
            if !isBusy || hasResult { commands.clear() }
        }
    }

    var speech: (any AnswerSpeech)?
    var explanation: DesktopExplanation?
    var explanationTask: Task<Void, Never>?
    var readingAnswer: Bool { speech != nil }
    var feedback: StepFeedback?
    var retryCount = 0
    var retrying: String?
    var revealTitle: String?
    var pageOffer: PageControls?
    var remaining: ArraySlice<AskText> = []
    var planFront: FrontApp?
    var layout: WindowPair.Review?
    var goals: GoalSeries?
    private var expectedWindow: PreparedWindowFocus?
    var answerWindow: ScreenLook.WindowReference?
    var formWindow: ScreenLook.WindowReference?
    let draft = AskDraft()
    let commands = AskDraft()
    let picture = DesktopWindowPicture()
    var commandID = UUID()
    var missedCommand = false
    var audioInput: MacAudioInput?
    var waitingForWake = false
    var wakePrefix: ContinuousClock.Instant?
    var voiceWatch: Task<Void, Never>?
    var lastPhrase: ContinuousClock.Instant?
    var pointingAt: CGPoint?
    var draftFront: FrontApp?
    private var correction: UnfinishedRequest?
    var typed = ""
    var appIcon: CGImage?

    func find(on mac: HostSessionController) async {
        guard !isBusy, remaining.isEmpty, !draft.isRecording else { return }
        guard draftFront == nil || draftFront == mac.frontmostAppObserver.frontApp() else { return reset() }
        draftFront = nil
        correction = nil
        retryCount = 0
        retrying = nil
        revealTitle = nil
        pageOffer = nil
        canEdit = false
        let app = mac.frontmostAppObserver.frontApp()?.app.bundleID.value
        let guided = mac.ask.services.preferences.guideOnly(app)
        currentMode = mode == .review && (mac.ask.services.assistant.showOnly || guided) ? .show : mode
        if !prepareLayout(on: mac) { return }
        if layout != nil || [.menus, .explore, .read, .plan].contains(currentMode) {
            guard canStart else { return finish(.unclear) }
            total = 1
            number = 1
            if currentMode == .plan, layout == nil { return await beginGoals(on: mac) }
            await start(currentMode == .menus ? menuQuery?.value ?? words : words, on: mac)
            return
        }
        guard case let .success(plan) = preview,
              currentMode == .review || plan.steps.count == 1 else { return finish(.unclear) }
        await beginSteps(plan, on: mac)
    }

    func beginSteps(_ plan: AskPlan, on mac: HostSessionController, requiring expected: FrontApp? = nil) async {
        guard let first = plan.steps.first else { return finish(.unclear) }
        total = plan.steps.count + (goals?.later.count ?? 0)
        number = 1
        remaining = plan.steps.dropFirst()
        if let goals { remaining.append(contentsOf: goals.later) }
        await start(first.value, on: mac, requiring: expected)
    }

    func beginLinked(_ request: Request, on mac: HostSessionController) {
        reset()
        currentMode = .review
        number = 1
        total = 1
        self.request = request
        planFront = request.front
        words = request.words
        phase = .looking
        watchForChanges(on: mac, until: request.deadline)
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

    func next(on mac: HostSessionController) async {
        if canContinueAnswer {
            guard await verifyAnswer(on: mac) else { return }
            currentMode = .review
            finish(.done)
        } else if hasResult {
            guard !remaining.isEmpty, await verifyResult(on: mac) else { return }
            finish(.done)
        }
        guard !isBusy, let step = remaining.first else { return }
        guard let planFront, mac.frontmostAppObserver.frontApp() == planFront else { return finish(.changed) }
        if await advanceGoal(on: mac, from: planFront) { return }
        remaining = remaining.dropFirst()
        number += 1
        await start(step.value, on: mac)
    }

    func start(_ text: String, on mac: HostSessionController, requiring expected: FrontApp? = nil) async {
        guard mac.ask.isOn else { return finish(.turnedOff) }
        guard let front = mac.frontmostAppObserver.frontApp() else { return finish(.noWindow) }
        guard expected == nil || expected == front else { return finish(.changed) }
        planFront = front
        feedback = nil
        words = text
        let began = ContinuousClock.now
        let next = Request(front, words: text)
        defer {
            if request === next { mac.ask.services.preferences.record(began.duration(to: .now)) }
        }
        request = next
        phase = .looking
        guard canContinue(next, on: mac) else { return }
        watchForChanges(on: mac, until: next.deadline)
        if let expectedWindow {
            self.expectedWindow = nil
            let focused = await expectedWindow.remainsFocused(while: next.permission(on: mac))
            guard canContinue(next, on: mac) else { return }
            guard focused else { return finish(.changed) }
        }
        await route(next, on: mac)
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

    func approve(on mac: HostSessionController) async {
        guard case let .review(control, action, method) = phase, let current = request, let look = current.look,
              currentMode == .review, canContinue(current, on: mac),
              !mac.ask.services.assistant.showOnly else { return }
        beginApprovedStep()
        let preparation = await mac.accessibilityReader.prepare(action, on: control, of: look)
        guard canContinue(current, on: mac) else { return }
        switch preparation {
        case .refused(.changed) where action == .press:
            await locateAgain(control, method: method, in: current, on: mac)
        case let .refused(end):
            finish(end)
        case let .ready(press):
            let outcome = await current.submit(press, on: mac)
            let activity = mac.ask.services.preferences.activity
            if case .type = action {
                activity.record(.text, outcome == .done ? .confirmed : .check)
            } else {
                activity.record(.control, outcome == .done ? (action == .press ? .sent : .confirmed) : .check)
            }
            await conclude(outcome, request: current, action: action, on: mac)
        }
    }

    func cancel(_ end: AskEnd = .stopped) {
        commands.clear()
        voiceWatch?.cancel()
        voiceWatch = nil
        audioInput = nil
        pointingAt = nil
        draft.clear()
        draftFront = nil
        correction = nil
        goals = nil
        if isBusy || !remaining.isEmpty || canEdit { finish(end) }
    }

    func reset() {
        cancel()
        words = ""
        typed = ""
        canEdit = false
        number = 0
        feedback = nil
        retrying = nil
        revealTitle = nil
        pageOffer = nil
        retryCount = 0
        total = 0
        phase = .idle
    }

    func edit(on mac: HostSessionController, retry: Bool = false) {
        guard canEdit, let correction, let planFront, mac.frontmostAppObserver.frontApp() == planFront,
              mac.currentInputBlock == nil, mac.activeSessionID == nil, mac.ask.isOn else { return reset() }
        reset()
        draftFront = planFront
        restore(correction, retry: retry)
    }

    func canContinue(_ current: Request, on mac: HostSessionController) -> Bool {
        guard request === current else { return false }
        if let end = refusal(for: current.front, on: mac, until: current.deadline) {
            finish(end)
            return false
        }
        return true
    }

    func refusal(
        for front: FrontApp,
        on mac: HostSessionController,
        until deadline: ContinuousClock.Instant
    ) -> AskEnd? {
        if !mac.ask.isOn { return .turnedOff }
        if let layout, !layout.isCurrent(on: mac) { return .changed }
        if let goals, goals.provider != mac.ask.services.assistant.provider ||
            mac.ask.services.assistant.showOnly || mac.ask.services.link.isPending { return .changed }
        if let provider = request?.generationProvider, provider != mac.ask.services.assistant.provider {
            return .changed
        }
        let preferences = mac.ask.services.preferences
        if !front.canAsk || !preferences.permits(front.app.bundleID.value) { return .protectedApp }
        if currentMode == .review || currentMode == .plan, preferences.guideOnly(front.app.bundleID.value),
           !mac.ask.services.link.readOnly || !mac.ask.services.link.isPending { return .protectedApp }
        if mac.activeSessionID != nil || mac.ask.task != nil { return .otherRequestOpen }
        if request?.stop.isSet == true || Task.isCancelled || deadline <= .now { return .stopped }
        if let reason = mac.currentInputBlock { return .blocked(reason) }
        if !mac.accessibilityChecker.isAccessibilityTrusted()
            || !mac.accessibilityChecker.canControl(.app(bundleID: front.app.bundleID.value)) {
            return .blocked(.accessibilityMissing)
        }
        return mac.frontmostAppObserver.frontApp() == front ? nil : .changed
    }

    func finish(_ end: AskEnd, focusedWindow: PreparedWindowFocus? = nil) {
        commands.clear()
        if let retrying, end == .nothingFound { words = retrying }
        let pendingMenu = currentMode == .review && !remaining.isEmpty && explicitMenuName != nil
        let hasContext = request?.look != nil || currentMode == .menus || currentMode == .plan
        canEdit = (hasContext || retrying != nil || pendingMenu)
            && currentMode != .explore
            && [.nothingFound, .unclear, .modelRefused, .modelNotReady, .otherLanguage].contains(end)
        revealTitle = canLookFurther ? request?.look?.revealButton?.name : nil
        pageOffer = canEdit ? request?.pageOffer : nil
        correction = canEdit ? unfinishedRequest(first: words) : nil
        if end != .done, end != .alreadySet { remaining = [] }
        if remaining.isEmpty { goals = nil }
        if remaining.isEmpty { layout = nil }
        expectedWindow = remaining.isEmpty ? nil : focusedWindow
        answerWindow = nil
        if remaining.first.flatMap({ NamedField($0.value) }) == nil { formWindow = nil }
        if end != .done { feedback = nil }
        retrying = nil
        request?.stop.set()
        filing = nil
        if remaining.isEmpty, !canEdit {
            planFront = nil
            watch?.cancel()
            watch = nil
        }
        request = nil
        if remaining.isEmpty, !canEdit { appIcon = nil }
        typed = ""
        if !canEdit { words = "" }
        phase = .ended(end)
    }
}

extension DesktopAsk {
    func take(_ finding: AskFinding, on mac: HostSessionController) {
        let show = currentMode != .review || mac.ask.services.assistant.showOnly
        switch finding {
        case let .step(control, action, method):
            phase = show ? .show(control, method) : .review(control, action, method)
        case let .needsText(control, method):
            phase = show ? .show(control, method) : .text(control, method)
        case let .choose(controls, method):
            phase = .choose(controls, method)
        case let .alreadySet(control) where show:
            phase = .show(control, .exactName)
        case let .finger(control, method):
            phase = .show(control, method)
        default:
            finish(finding.plainEnd)
        }
    }

    private func route(_ next: Request, on mac: HostSessionController) async {
        if let layout, layout.pair.request == next.words {
            phase = .suggestion(layout.suggestion)
            return
        }
        if currentMode == .plan { return await planGoal(next, on: mac) }
        if next.helpName != nil, currentMode == .review || currentMode == .show {
            await readControls(next, on: mac)
            return
        }
        if currentMode == .read || (currentMode == .review && isReadingRequest(next.words)) {
            currentMode = .read
            phase = .readConsent
            return
        }
        if currentMode == .review, WindowAnswer.recognizes(next.words) {
            currentMode = .explore
        }
        if currentMode == .menus || (currentMode == .review && explicitMenuName != nil) {
            await searchMenus(next, on: mac, direct: currentMode == .review)
            return
        }
        guard currentMode == .review else { return await readControls(next, on: mac) }
        await reviewRequest(next, on: mac)
    }

    func placeWindow(_ move: PreparedWindowMove, restore: Bool, on mac: HostSessionController) async {
        guard !move.alreadyInPlace, phase == .window(move, restore: restore), currentMode == .review, let request,
              !mac.ask.services.assistant.showOnly, canContinue(request, on: mac) else { return }
        phase = .acting
        let result = await request.move(move, restore: restore, on: mac)
        mac.ask.services.preferences.activity.record(
            restore ? .restore : .window,
            result == .done ? .confirmed : .check
        )
        guard canContinue(request, on: mac) else { return }
        guard result == .done else { return finish(result) }
        if restore {
            remaining = []
            finish(.done)
            phase = .restoredWindow
        } else {
            phase = .window(move, restore: true)
        }
    }

    func approveAppChange(on mac: HostSessionController) async {
        guard case let .bringForward(app) = phase, let request,
              currentMode == .review || (currentMode == .plan && request.destinationGoal != nil),
              !mac.ask.services.assistant.showOnly, canContinue(request, on: mac) else { return }
        let destination = request.destinationGoal
        let command = destination?.command ?? request.words
        guard mac.ask.services.preferences.permits(app.identifier),
              destination == nil || !mac.ask.services.preferences.guideOnly(app.identifier),
              mac.ask.services.applications.resolve(command, from: request.front) == .destination(app) else {
            return finish(.changed)
        }
        phase = .acting
        if mac.ask.services.link.pending === request { mac.ask.services.link.opening = request }
        watch?.cancel()
        let result = await mac.ask.services.applications.change(
            from: request.front,
            to: app,
            on: mac,
            while: request.allowed
        )
        guard self.request === request else { return }
        switch result {
        case let .refused(end):
            mac.ask.services.preferences.activity.record(.app, .stopped)
            finish(end)
        case let .arrived(front):
            mac.ask.services.preferences.activity.record(.app, .confirmed)
            if let end = refusal(for: front, on: mac, until: request.deadline) { return finish(end) }
            planFront = front
            appIcon = WindowAppIcon.source(processID: front.processID, bundleID: front.app.bundleID.value)
            if let destination {
                request.stop.set()
                await start(destination.goal, on: mac, requiring: front)
                return
            }
            watchForChanges(on: mac, until: request.deadline)
            finish(.done)
            await continueIfRequested(on: mac)
        }
    }

    @discardableResult
    func searchMenus(
        _ current: Request,
        on mac: HostSessionController,
        direct: Bool,
        fallback: Bool = false
    ) async -> Bool {
        guard let query = direct ? explicitMenuName ?? menuQuery : menuQuery else {
            finish(.unclear)
            return true
        }
        let result = await current.lookup(query, exact: direct, on: mac)
        guard canContinue(current, on: mac) else { return true }
        switch result {
        case let .matches(matches):
            if fallback, matches.rows.contains(where: { AskFinder.requiresManualMenu($0.command) }) {
                return false
            }
            appIcon = WindowAppIcon.source(processID: current.front.processID, bundleID: matches.app.bundleID.value)
            phase = .menus(matches)
            if direct, matches.rows.count == 1, !matches.hasMore, let row = matches.rows.first, row.isAvailable {
                await reviewMenu(row, on: mac)
            }
        case let .refused(end):
            if fallback, end == .nothingFound { return false }
            finish(end)
        }
        return true
    }

    func reviewMenu(_ row: MenuCommandMatch, on mac: HostSessionController) async {
        guard case let .menus(items) = phase, row.isAvailable, items.rows.contains(row),
              !AskFinder.requiresManualMenu(row.command),
              !mac.ask.services.preferences.guideOnly(row.command.app.value),
              let current = request, !mac.ask.services.assistant.showOnly,
              canContinue(current, on: mac) else { return }
        phase = .looking
        let target = await mac.accessibilityReader.prepare(row.command, in: current.front)
        guard canContinue(current, on: mac) else { return }
        guard case let .ready(press) = target else { return finish(.changed) }
        current.menu = press
        phase = .menuReview(row)
    }

    func approveMenu(on mac: HostSessionController) async {
        guard case let .menuReview(row) = phase, currentMode == .menus || currentMode == .review, let current = request,
              let earlier = current.menu, canContinue(current, on: mac),
              !AskFinder.requiresManualMenu(row.command),
              !mac.ask.services.preferences.guideOnly(row.command.app.value),
              !mac.ask.services.assistant.showOnly else { return }
        beginApprovedStep()
        if case let .read(before) = await mac.accessibilityReader.readScreen(current.front) {
            guard canContinue(current, on: mac) else { return }
            guard !before.reading.isQuestion else { return finish(.changed) }
            current.look = before
        }
        let latest = await mac.accessibilityReader.prepare(row.command, in: current.front)
        guard canContinue(current, on: mac) else { return }
        guard case let .ready(press) = latest, press.stillMatches(earlier) else { return finish(.changed) }
        let result = await current.submit(press, on: mac)
        mac.ask.services.preferences.activity.record(.menu, result == .done ? .sent : .check)
        await conclude(result, request: current, action: .press, on: mac)
    }
}

extension DesktopAsk {
    func beginApprovedStep() {
        phase = .acting
        confirmingStep = true
    }
}
