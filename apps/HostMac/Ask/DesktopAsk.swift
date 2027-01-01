import AccessibilityReader
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation
import Observation

@MainActor
@Observable
final class DesktopAsk {
    var mode = Mode.review
    var number = 0
    var total = 0
    var canEdit = false
    var currentMode = Mode.review
    var request: Request?
    var filing: DesktopFilingSession?
    var watch: Task<Void, Never>?
    var replacement: String?
    var isEditingText = false
    var confirmingStep = false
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
            if phase == .idle { mode = .review }
            if !isBusy || hasResult { commands.clear() }
            talk.changedAt = .now
            if case let .show(control, _) = phase { talk.conversation.finish(.locate(control.name)) }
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
    var rawChordSteps: Set<Int> = []
    var planFront: FrontApp?
    var layout: WindowPair.Review?
    var goals: GoalSeries?
    private var expectedWindow: PreparedWindowFocus?
    var answerWindow: ScreenLook.WindowReference?
    var formWindow: ScreenLook.WindowReference?
    let draft = AskDraft()
    let commands = AskDraft()
    let picture = DesktopWindowPicture()
    let talk = DesktopTalk()
    var commandID = UUID()
    var missedCommand = false
    var audioInput: MacAudioInput?
    var waitingForWake = false
    var wakePrefix: ContinuousClock.Instant?
    var voiceWatch: Task<Void, Never>?
    var lastPhrase: ContinuousClock.Instant?
    var pointingAt: CGPoint?
    var draftFront: FrontApp?
    private(set) var correction: UnfinishedRequest?
    var typed = ""
    var appIcon: CGImage?

    func find(
        on mac: HostSessionController,
        pending: CapabilityCall? = nil,
        keeping: [DesktopTalk.Planned] = [],
        trusted: Bool = false
    ) async {
        guard !isBusy, remaining.isEmpty, !draft.isRecording else { return }
        let trusted = trusted && !talk.keepsPhoneWords
        talk.isTrusted = trusted
        if trusted { talk.isHeardByPhone = false }
        if mode == .review, await handleWatchLearn(words, on: mac, trusted: trusted) { return }
        if mode == .review, !talk.isUndoing, isSingleSessionUndo(words) {
            await undoLastAction(on: mac, trusted: trusted, spoken: words)
            return
        }
        if mode == .review, resolvePendingFileChoice(words, on: mac) {
            return
        }
        if mode == .review, applyGuideModeIfRequested() {
            talk.forgetRequest()
            talk.notice = nil
            await run(on: mac)
            return
        }
        if mode == .review {
            let start = (halts: talk.halts, words: words)
            await talk.refreshNames(from: mac.ask.services.applications.running())
            guard !isBusy, remaining.isEmpty, start == (talk.halts, words) else { return }
            guard understand(on: mac, pending: pending, keeping: keeping) else { return await takeBack(on: mac) }
        } else {
            talk.forgetRequest()
            talk.notice = nil
        }
        await run(on: mac)
    }

    func run(on mac: HostSessionController) async {
        guard !isBusy, remaining.isEmpty, !draft.isRecording else { return }
        guard draftFront == nil || draftFront == mac.frontmostAppObserver.frontApp() else { return reset() }
        draftFront = nil
        let exact = takeExactPlan()
        rawChordSteps = []
        correction = nil
        retryCount = 0
        retrying = nil
        revealTitle = nil
        pageOffer = nil
        canEdit = false
        let app = mac.frontmostAppObserver.frontApp()?.app.bundleID.value
        let guided = mac.ask.services.preferences.guideOnly(app)
        let forceShow = applyGuideModeIfRequested() || talk.guideRequested
        talk.guideRequested = false
        currentMode = mode == .review && (mac.ask.services.assistant.showOnly || guided || forceShow) ? .show : mode
        if !prepareLayout(on: mac) { return }
        if layout != nil || [.menus, .explore, .read, .plan].contains(currentMode) {
            guard canStart else { return finish(.unclear) }
            total = 1
            number = 1
            if currentMode == .plan, layout == nil { return await beginGoals(on: mac) }
            await start(currentMode == .menus ? menuQuery?.value ?? words : words, on: mac)
            return
        }
        let parsed: Result<AskPlan, AskPlan.Problem>
        let pendingChords = talk.pendingRawChordSteps
        talk.pendingRawChordSteps = []
        if let exact {
            rawChordSteps = pendingChords
            parsed = exact
        } else if let withChords = try? DesktopPlan.makeWithChords(words) {
            rawChordSteps = pendingChords.union(withChords.rawChords)
            parsed = .success(withChords.plan)
        } else {
            rawChordSteps = pendingChords
            parsed = preview
        }
        guard case let .success(plan) = parsed,
              currentMode == .review || currentMode == .show || plan.steps.count == 1 else { return finish(.unclear) }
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

    func next(on mac: HostSessionController) async {
        if canContinueGuideStep { return await continueGuideStep(on: mac) }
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
        talk.forgetPicture()
        guard mac.ask.isOn else { return finish(.turnedOff) }
        guard let front = mac.frontmostAppObserver.frontApp() else { return finish(.noWindow) }
        guard expected == nil || expected == front else { return finish(.changed) }
        planFront = front
        feedback = nil
        words = text
        if isOutOfScope(text, in: front.app.bundleID.value) { return stopOutsideSkill() }
        let next = Request(front, words: text)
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
        guard request === next || request == nil else { return }
        keepsSkillLimits()
        await proceed(on: mac)
    }

    func cancel(_ end: AskEnd = .stopped) {
        talk.halts += 1
        clear(end)
    }

    private func clear(_ end: AskEnd) {
        commands.clear()
        voiceWatch?.cancel()
        voiceWatch = nil
        if !talk.isOn {
            audioInput?.clearSpeechSamples()
            audioInput = nil
        }
        pointingAt = nil
        draft.clear()
        draftFront = nil
        talk.drafted = []
        talk.clearGrounding()
        talk.guideRequested = false
        talk.pendingUndoCommit = false
        talk.isUndoing = false
        correction = nil
        goals = nil
        if isBusy || !remaining.isEmpty || canEdit { finish(end) }
    }

    func reset() {
        clear(.stopped)
        talk.forgetPicture()
        talk.isFromVoice = false
        talk.isSpeakerVerified = false
        talk.pendingFileChoices = []
        talk.pendingFileChoicesComplete = true
        words = ""
        typed = ""
        canEdit = false
        number = 0
        rawChordSteps = []
        feedback = nil
        retrying = nil
        revealTitle = nil
        pageOffer = nil
        retryCount = 0
        total = 0
        phase = .idle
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
        talk.pendingUndoCommit = false
        talk.isUndoing = false
        if let retrying, end == .nothingFound { words = retrying }
        let missedMenu = (currentMode == .review || currentMode == .show) && explicitMenuName != nil
        let hasContext = request?.look != nil || currentMode == .menus || currentMode == .plan
            || currentMode == .review && DestinationGoal(words) != nil
        canEdit = (hasContext || retrying != nil || missedMenu)
            && currentMode != .explore
            && [.nothingFound, .unclear, .modelRefused, .modelNotReady, .otherLanguage].contains(end)
        revealTitle = canLookFurther ? request?.look?.revealButton?.name : nil
        pageOffer = canEdit ? request?.pageOffer : nil
        correction = canEdit ? unfinishedRequest(first: words) : nil
        if end != .done, end != .alreadySet { remaining = [] }
        if remaining.isEmpty {
            goals = nil
            layout = nil
            rawChordSteps = []
            talk.clearGrounding()
            talk.guideRequested = false
        }
        expectedWindow = remaining.isEmpty ? nil : focusedWindow
        answerWindow = nil
        if remaining.first.flatMap({ NamedField($0.value) }) == nil { formWindow = nil }
        noteEnd(end)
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
    func canContinue(_ current: Request, on mac: HostSessionController) -> Bool {
        guard request === current else { return false }
        if let end = refusal(for: current.front, on: mac, until: current.deadline) {
            finish(end)
            return false
        }
        return keepsSkillLimits()
    }

    func take(_ finding: AskFinding, on mac: HostSessionController) {
        let show = currentMode != .review || mac.ask.services.assistant.showOnly
        switch finding {
        case let .step(control, action, method):
            phase = show ? .show(control, method) : .review(control, action, method)
        case let .needsText(control, method):
            typed = request.flatMap { SpokenEntry($0.words)?.likelyText } ?? ""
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
        keepsSkillLimits()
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
        let isFreeRequest = currentMode == .review || onlyPoints(next, on: mac)
        if currentMode == .read || (isFreeRequest && isReadingRequest(next.words)) {
            currentMode = .read
            phase = .readConsent
            return
        }
        if currentMode == .review, await checkNamedFileRequest(next, on: mac) {
            return
        }
        if isFreeRequest, WindowAnswer.recognizes(next.words) {
            currentMode = .explore
        }
        if currentMode == .menus || (isFreeRequest && explicitMenuName != nil) {
            await searchMenus(next, on: mac, direct: currentMode != .menus)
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
        await mac.accessibilityReader.invalidateScreenCache()
        mac.ask.services.preferences.activity.record(
            restore ? .restore : .window,
            result == .done ? .confirmed : .check
        )
        guard canContinue(request, on: mac) else { return }
        guard result == .done else { return finish(result) }
        if restore {
            if talk.pendingUndoCommit {
                talk.commitUndoEntry()
            } else if case let .windowMove(top)? = talk.peekUndoTarget()?.target, top == move {
                talk.discardUndoEntry()
            }
            remaining = []
            finish(.done)
            phase = .restoredWindow
        } else {
            let spot = WindowSpot(command: request.words) ?? WindowSpot(.center)
            if !talk.isUndoing { talk.recordWindowMove(move, app: request.front.app, spot: spot, on: mac) }
            noteStep(request)
            if remaining.isEmpty { talk.conversation.end(.done) }
            phase = .window(move, restore: true)
            await proceed(on: mac)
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
            await mac.accessibilityReader.invalidateScreenCache()
            mac.ask.services.preferences.activity.record(.app, .confirmed)
            talk.conversation.finish(.openApp(app.name))
            if talk.pendingUndoCommit {
                talk.commitUndoEntry()
            } else if !talk.isUndoing {
                let from = UndoLedger.Place(app: request.front.app.name, bundleID: request.front.app.bundleID.value)
                let to = UndoLedger.Place(app: front.app.name, bundleID: front.app.bundleID.value)
                talk.recordUndoEntry(
                    .appSwitch(from: from, to: to),
                    target: .appSwitch(fromBundleID: from.bundleID),
                    on: mac
                )
            }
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

    func approve(on mac: HostSessionController) async {
        guard case let .review(control, action, method) = phase, let current = request, let look = current.look,
              currentMode == .review, action != .type(""), canContinue(current, on: mac),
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
            await mac.accessibilityReader.invalidateScreenCache()
            if outcome == .done {
                noteStep(current, control: control, action: action)
                if talk.pendingUndoCommit {
                    talk.commitUndoEntry()
                } else {
                    await recordUndo(action, on: control, look: look, in: current.front, on: mac)
                }
            }
            let activity = mac.ask.services.preferences.activity
            if case .type = action {
                activity.record(.text, outcome == .done ? .confirmed : .check)
            } else {
                activity.record(.control, outcome == .done ? (action == .press ? .sent : .confirmed) : .check)
            }
            await conclude(outcome, request: current, action: action, on: mac)
        }
    }
}
