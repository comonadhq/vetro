import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

extension DesktopAsk {
    var words: String {
        get { draft.text }
        set {
            stopSpeaking()
            draft.text = newValue
        }
    }

    var appName: String? { planFront?.app.name }
    var isBusy: Bool { request != nil || isPaused }

    func frame(of control: ScreenControl) -> CGRect? {
        request?.look?.frame(of: control)
    }

    var hasResult: Bool {
        if case .window(_, true) = phase { return true }
        return filing?.isFinished == true
    }

    var isPaused: Bool {
        if case .paused = phase { return true }
        return false
    }

    var canPause: Bool {
        guard retrying == nil else { return false }
        return switch phase {
        case .review(_, .type, _), .text: false
        case .review, .choose, .menus, .menuReview, .bringForward, .site, .scroll, .windows, .focus,
             .window(_, false), .rowConsent, .suggestion: true
        default: false
        }
    }

    var isGuideDraft: Bool { GuideRequest.parse(words) != nil }

    var preview: Result<AskPlan, AskPlan.Problem> {
        Result(catching: { () throws(AskPlan.Problem) in
            if mode == .review { return try DesktopPlan.make(words) }
            if mode == .show, let guide = GuideRequest.parse(words) { return try DesktopPlan.make(guide) }
            return try AskPlan(words)
        })
    }

    func takeExactPlan() -> Result<AskPlan, AskPlan.Problem>? {
        guard !talk.planned.isEmpty, talk.planned.map(\.words).joined(separator: "; ") == words else {
            talk.planned = []
            return nil
        }
        let steps = talk.planned.compactMap { try? AskText($0.words) }
        guard steps.count == talk.planned.count else { return .failure(.tooLong) }
        return Result(catching: { () throws(AskPlan.Problem) in try AskPlan(exactly: steps) })
    }

    var canStart: Bool {
        guard !draft.isRecording else { return false }
        if mode == .plan { return GoalSeries.parse(words) != nil }
        if mode == .explore || mode == .read { return words.utf8.count <= AskWireLimits.maxRequestBytes }
        if mode == .menus { return menuQuery != nil }
        guard case let .success(plan) = preview else { return false }
        return mode == .review || (mode == .show && isGuideDraft) || plan.steps.count == 1
    }
}

extension ScreenLook {
    var locatedControls: [ScreenControl] {
        reading.controls.filter { frame(of: $0) != nil }
    }
}

extension DesktopAsk {
    var statusLine: String {
        switch phase {
        case .idle: "Ask Vetro"
        case .looking: currentMode == .plan ? "Planning steps…" : "Reading this window…"
        case .acting: "Applying step…"
        case .bringForward: "Review app switch"
        case .windows: "Choose a window"
        case .focus: "Review window switch"
        case .share: "Review shared controls"
        case .tool: "Review connected tool"
        case .readConsent, .rowConsent: "Review reading access"
        case let .reading(reading):
            reading.colors == nil ? explanation?.status ?? reading.sourceTitle : "Colors & Shapes"
        case .scroll: "Review scroll"
        case .site: "Review website"
        case .suggestion: layout != nil || currentMode == .plan ? "Review the plan" : "Suggested next step"
        case .files:
            if !remaining.isEmpty, case .moved(_, nil) = filing?.stage {
                "Ready for the next step"
            } else {
                filing?.statusLine ?? "Organize files"
            }
        case let .window(move, _) where move.alreadyInPlace: "Window already in place"
        case let .window(_, restore): restore ? "Window moved" : "Review window placement"
        case .restoredWindow: "Window restored"
        case .choose: overview == nil ? "Choose a control" : "Explore this window"
        case .menus: "Choose a command"
        case .menuReview, .review: "Ready for review"
        case .text: "Review the text"
        case .paused: "Paused"
        case .show: "Highlighted on screen"
        case .label: "Highlighted button"
        case .ended(.done): remaining.isEmpty ? feedback?.status ?? "Step sent" : "Ready for the next step"
        case .ended(.stopped): "Stopped"
        case .ended: "Check the result"
        }
    }
}

extension DesktopFilingSession {
    var statusLine: String {
        switch stage {
        case .source: return "Choose a folder"
        case .finding: return request.original == nil ? "Finding matches…" : "Checking folder…"
        case .preview: return "Ready for review"
        case let .working(receipt, undo):
            if request.original != nil { return undo ? "Restoring name…" : "Renaming folder…" }
            if undo { return "Restoring files…" }
            if receipt.plan.items.isEmpty { return "Creating folder…" }
            return "Moving file \(receipt.count + 1) of \(receipt.plan.items.count)…"
        case .moved(_, nil): return "Done"
        case .moved, .failed: return "Check the folder"
        case .restored: return "Undone"
        }
    }
}

extension AskEnd {
    var desktopMessage: String {
        switch self {
        case .done: "Step sent. Check the result in the app."
        case .alreadySet: "Already set."
        case .changed, .notInPicture: "The window changed or the control is covered. Check the app and try again."
        case .noWindow: "Click a window in another app first."
        case .protectedApp: "Ask is unavailable in this app."
        case .blocked(.accessibilityMissing): "Allow Vetro to control this app in Privacy & Security → Accessibility."
        case .blocked: "Input is blocked. Check View-Only, the lock screen or any open password field."
        case .modelNotOnThisMac, .modelTurnedOff, .modelNotReady, .modelRefused, .otherLanguage:
            "The model could not choose a control. Try its exact name."
        case .nothingFound, .unclear: "No match. Try the exact name of a control in the front window."
        case .stopped: "Stopped."
        case .unconfirmed: "The app did not confirm the change. Check the result before trying again."
        default: "Vetro could not confirm this step. Check the app before trying again."
        }
    }
}

extension DesktopAsk {
    func dictate(on mac: HostSessionController, using backend: any DictationInput) {
        guard !isBusy, !canEdit, remaining.isEmpty,
              let front = availableTarget(on: mac) else { return }
        let originalMode = mode
        let startedEmpty = words.isEmpty
        draftFront = front
        let options = mac.ask.services.preferences
        let style = options.listening
        stopSpeaking()
        talk.heardDuringSpeech = false
        lastPhrase = nil
        wakePrefix = nil
        waitingForWake = style == .wake
        draft.start(
            with: backend,
            locale: options.locale,
            recoverAudio: [.continuous, .wake, .pause].contains(style) && options.input.isEmpty,
            restarting: { [weak self] in
                self?.wakePrefix = nil
                self?.waitingForWake = style == .wake
                self?.lastPhrase = nil
                if self?.draft.text.isEmpty == true { self?.talk.heardDuringSpeech = false }
                self?.audioInput?.clearSpeechSamples()
                self?.talk.clearGrounding()
            },
            completed: { [weak self, weak mac] in
                guard let self, let mac else { return }
                let nearSpeech = self.talk.heardDuringSpeech || self.isWithinUntrustedSpeechWindow
                self.talk.heardDuringSpeech = false
                self.finishDictation(
                    on: mac,
                    front: front,
                    originalMode: originalMode,
                    startedEmpty: startedEmpty,
                    nearSpeech: nearSpeech
                )
            },
            transcript: { [weak self, weak mac] words, final in
                guard let self else { return "" }
                let cleaned = self.transcribe(words, final: final)
                if !cleaned.isEmpty, self.isWithinUntrustedSpeechWindow {
                    self.talk.heardDuringSpeech = true
                }
                if let mac {
                    let combined = (self.draft.text + " " + cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty { self.freezeGroundingIfNeeded(for: combined, on: mac) }
                }
                return cleaned
            },
            while: { [weak self, weak mac] in
                guard let self, let mac else { return false }
                return self.mode == originalMode && self.availableTarget(on: mac) == front
            }
        )
        monitorVoice(style, on: mac, front: front)
    }

    private func finishDictation(
        on mac: HostSessionController,
        front: FrontApp,
        originalMode: Mode,
        startedEmpty: Bool,
        nearSpeech: Bool
    ) {
        guard phase == .idle, availableTarget(on: mac) == front,
              mode == originalMode, !words.isEmpty else { return }
        if startedEmpty, originalMode == .review || originalMode == .show {
            words = mac.ask.services.preferences.correcting(words)
        }
        let preserved = takePreservedGrounding(for: words)
        if preserved.0 != nil { restorePreservedGrounding(preserved) } else { talk.clearGrounding() }
        guard mac.ask.services.preferences.previewSpeech, canStart else {
            audioInput?.clearSpeechSamples()
            return
        }
        beginSpokenRequest(on: mac)
        let speechTrusted = !nearSpeech || (mac.ask.services.voiceprint.isEnabled && talk.isSpeakerVerified)
        let phrase = words
        Task {
            guard self.words == phrase, self.phase == .idle, self.draftFront == front,
                  self.availableTarget(on: mac) == front, self.mode == originalMode else {
                self.clearSpokenOrigin()
                self.talk.isSpoken = false
                return
            }
            await self.find(on: mac, trusted: startedEmpty && speechTrusted)
            self.talk.isSpoken = false
        }
    }

    func refreshDraft(on mac: HostSessionController) -> FrontApp? {
        if !mac.ask.isOn || mac.activeSessionID != nil || mac.currentInputBlock != nil {
            talk.forgetAll()
            mac.ask.services.voiceprint.cancelEnrollment()
            mac.ask.services.calibration.cancel()
        }
        let front = availableTarget(on: mac)
        if !isBusy, !canEdit, remaining.isEmpty {
            if draftFront != nil, draftFront != front || front == nil {
                draft.clear()
            }
            draftFront = front
        }
        return front
    }

    func availableTarget(on mac: HostSessionController) -> FrontApp? {
        guard mac.ask.isOn, mac.activeSessionID == nil, mac.currentInputBlock == nil,
              let front = mac.frontmostAppObserver.frontApp(), front.canAsk,
              mac.ask.services.preferences.permits(front.app.bundleID.value),
              mac.accessibilityChecker.isAccessibilityTrusted(),
              mac.accessibilityChecker.canControl(.app(bundleID: front.app.bundleID.value)) else { return nil }
        return front
    }
}

extension DesktopAsk {
    var menuQuery: MenuSearchText? {
        try? MenuSearchText(words.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var explicitMenuName: MenuSearchText? {
        guard let match = words.wholeMatch(of: /(?:menu|choose menu|run menu) (.+)/.ignoresCase()) else {
            return nil
        }
        return try? MenuSearchText(match.1.trimmingCharacters(in: .whitespaces))
    }

    var navigationMenuName: MenuSearchText? {
        guard case let .menu(title) = NavigationCommand(words) else { return nil }
        return try? MenuSearchText(title)
    }
}

extension AskPlan {
    init(exactly steps: [AskText]) throws(Problem) {
        guard !steps.isEmpty, steps.count <= Self.maximum else { throw .invalid }
        self.steps = steps
    }
}

extension MenuMatches {
    func exactTitles(for query: MenuSearchText) -> MenuMatches? {
        let exact = rows.filter { row in
            let title = row.command.title.replacing(/(?:…|\.\.\.)$/, with: "")
            return row.command.title.localizedCaseInsensitiveCompare(query.value) == .orderedSame ||
                title.localizedCaseInsensitiveCompare(query.value) == .orderedSame
        }
        guard !exact.isEmpty else { return nil }
        return try? MenuMatches(app: app, rows: exact, hasMore: hasMore)
    }
}

extension DesktopAsk {
    enum Mode: Hashable {
        case review, show, explore, menus, read, plan
    }

    enum Phase: Equatable {
        case idle
        case looking
        case files
        case share([ScreenControl])
        case tool(DesktopToolPreview)
        case readConsent
        case rowConsent(String, String)
        case reading(DesktopReading)
        case scroll(Double, Double)
        case site(DesktopSite)
        case suggestion(SuggestedRoute)
        case window(PreparedWindowMove, restore: Bool)
        case windows([PreparedWindowFocus])
        case focus(PreparedWindowFocus)
        case restoredWindow
        case bringForward(DesktopAppTarget)
        case choose([ScreenControl], AskMethod)
        case text(ScreenControl, AskMethod)
        case review(ScreenControl, AskAction, AskMethod)
        case show(ScreenControl, AskMethod)
        case label(String, CGRect)
        case menus(MenuMatches)
        case menuReview(MenuCommandMatch)
        case acting
        case paused(ContinuousClock.Instant, takeover: Bool)
        case ended(AskEnd)
    }

    @MainActor
    final class Request {
        let front: FrontApp
        let words: String
        let stop = StopMark()
        let started = ContinuousClock.now
        var deadline: ContinuousClock.Instant { started + .seconds(120) }
        var scanFailed = false
        var generationProvider: AskProvider?
        var destinationGoal: DestinationGoal?
        var pageOffer: PageControls?
        var visualSearch = false
        var appPlan: [DesktopTalk.Planned]?
        var unmatchedRow: Int?
        var browsingControls = false
        var isGuess = false
        var movedControl: ScreenControl?
        var help: String?
        var inspection: WindowInspection?
        var canvas: WindowCanvas?
        var link: ScreenLink?
        var label: WindowLabel?
        var scroll: WindowScroll?
        var isGuideScroll = false
        var look: ScreenLook?
        var menu: PreparedPress?

        var allowed: @Sendable () -> Bool {
            { [stop, deadline] in !stop.isSet && deadline > .now && !Task.isCancelled }
        }

        init(_ front: FrontApp, words: String) {
            self.front = front
            self.words = words
        }
    }
}

extension DesktopAsk.Phase {
    var highlightedControl: ScreenControl? {
        switch self {
        case let .text(control, _), let .show(control, _), let .review(control, _, _): control
        default: nil
        }
    }
}
