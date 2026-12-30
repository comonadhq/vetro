import AccessibilityReader
import AppKit
import AskEngine
import Commander
import CoreProtocol
import Observation

extension DesktopAsk {
    func isReadingRequest(_ text: String) -> Bool {
        if DesktopReading.recognizes(text) { return true }
        if WindowAnswer.recognizes(text) || text.lowercased().hasPrefix("what is this") ||
            text.lowercased().hasPrefix("what does this do") { return false }
        return text.hasSuffix("?") && text.prefixMatch(
            of: /(?:when|where|why|which|what|who|how|is|are|does|did|can you read)[ ]/.ignoresCase()
        ) != nil
    }

    func rowSuggestionProvider(on mac: HostSessionController) -> AskProvider? {
        guard words.contains("?") || request?.visualSearch == true,
              DesktopReading.permitsSuggestion(words), skillModel(on: mac) != nil else { return nil }
        return mac.ask.services.assistant.provider
    }

    func inspect(on mac: HostSessionController, image: Bool) async {
        guard let request, currentMode == .read, canContinue(request, on: mac) else { return }
        switch phase {
        case .readConsent, .reading: break
        default: return
        }
        let suggestionProvider = rowSuggestionProvider(on: mac)
        if let suggestionProvider { request.generationProvider = suggestionProvider }
        let valid = request.permission(on: mac, image: image)
        phase = .looking
        request.scanFailed = false
        guard let result = await mac.accessibilityReader.inspectWindow(
                  request.front, readingText: true, continuing: request.inspection, while: valid
              ),
              canContinue(request, on: mac), valid() else {
            if self.request === request { finish(.changed) }
            return
        }
        request.inspection = result
        let reading: DesktopReading
        if image {
            guard let frame = result.imageArea,
                  let answer = await DesktopImageReader.read(
                      frame,
                      images: result.images,
                      lookingForPictures: request.visualSearch,
                      front: request.front,
                      while: valid
                  ),
                  await Task.detached(operation: { result.isCurrent(while: valid) }).value else {
                if self.request === request {
                    request.scanFailed = true
                    phase = .readConsent
                }
                return
            }
            reading = answer
        } else {
            reading = DesktopReading(result.visible, image: false, partial: !result.complete)
        }
        guard canContinue(request, on: mac), valid() else { return }
        phase = .reading(reading)
        if suggestionProvider != nil, reading.answer(words).rows.isEmpty {
            await suggestRow(on: mac)
        }
        speakReply(for: request, on: mac)
    }

    func suggestRow(on mac: HostSessionController) async {
        guard explanation == nil, case var .reading(reading) = phase, reading.colors == nil,
              let request, let model = skillModel(on: mac),
              canContinue(request, on: mac) else { return }
        let query = words
        let suggestion = await reading.matching(query, app: request.front.app.name, model: model)
        guard canContinue(request, on: mac), phase == .reading(reading), words == query else { return }
        reading.suggestion = suggestion
        phase = .reading(reading)
    }

    func speakReading(on mac: HostSessionController, using voice: any AnswerSpeech, automatic: Bool = false) {
        guard case let .reading(reading) = phase, let request, !draft.isRecording, !commands.isRecording,
              !readingAnswer, !mac.ask.services.link.isPending, canContinue(request, on: mac) else { return }
        let message: String
        if let explanation {
            guard case let .answer(text) = explanation else { return }
            message = text
        } else {
            let answer = reading.answer(words)
            message = automatic && !answer.speakRow ? answer.title : answer.spoken
        }
        guard request.permission(on: mac, image: reading.isImage)() else { return finish(.changed) }
        beginSpeaking(message, using: voice)
    }

    func acceptSuggestion(on mac: HostSessionController) async {
        await prepareSuggestion(on: mac, edit: false)
    }

    func navigate(_ next: Request, on mac: HostSessionController) async -> Bool {
        if let site = DesktopSite.resolve(next.words, from: next.front) {
            guard mac.ask.services.preferences.permits(site.bundle),
                  !mac.ask.services.preferences.guideOnly(site.bundle) else {
                finish(.protectedApp)
                return true
            }
            phase = .site(site)
            return true
        }
        let text = next.words.lowercased()
        if (text.contains("://") && AskFinder.canNameButton(next.words)) ||
            text.hasPrefix("visit ") || text.hasPrefix("search the web for ") ||
            text.contains(/^(?:open|browse to|go to) \S+\.\S+ (?:in|with)[ ]/) {
            finish(.unclear)
            return true
        }
        guard case let .scroll(down, amount) = CapabilityCall(next.words, apps: talk.apps) else { return false }
        let inspection = await mac.accessibilityReader.inspectWindow(
            next.front, readingText: false, while: next.permission(on: mac)
        )
        guard canContinue(next, on: mac) else { return true }
        let distance: WindowInspection.ScrollDistance = switch amount {
        case .small: .small
        case .normal: .normal
        case .large: .large
        case .edge: .edge
        }
        guard let scroll = inspection?.scroll(down: down, distance: distance) else {
            finish(.nothingFound)
            return true
        }
        next.scroll = scroll
        phase = .scroll(scroll.start, scroll.target)
        return true
    }

    func proposeScroll(
        down: Bool, near item: ScreenControl, in look: ScreenLook, request: Request, on mac: HostSessionController
    ) async {
        let scroll = await mac.accessibilityReader.scroll(
            down: down, near: item, in: look, front: request.front, while: request.permission(on: mac)
        )
        guard canContinue(request, on: mac) else { return }
        guard let scroll else { return finish(.nothingFound) }
        request.scroll = scroll
        phase = .scroll(scroll.start, scroll.target)
    }

    func approveScroll(on mac: HostSessionController) async {
        guard case .scroll = phase, currentMode == .review, let request, let scroll = request.scroll,
              !mac.ask.services.assistant.showOnly, canContinue(request, on: mac) else { return }
        phase = .acting
        let result = await request.move(scroll, on: mac)
        await mac.accessibilityReader.invalidateScreenCache()
        mac.ask.services.preferences.activity.record(.scroll, result == .done ? .confirmed : .check)
        guard canContinue(request, on: mac) else { return }
        if result == .done, let target = retrying {
            retrying = nil
            request.stop.set()
            await start(target, on: mac)
        } else {
            if result == .done {
                feedback = .scroll
                noteStep(request)
                if talk.pendingUndoCommit {
                    talk.commitUndoEntry()
                } else if !talk.isUndoing {
                    let app = request.front.app
                    let place = UndoLedger.Place(
                        app: app.name, bundleID: app.bundleID.value, windowTitle: scroll.windowTitle
                    )
                    talk.recordUndoEntry(
                        .scroll(place, start: scroll.start, target: scroll.target),
                        target: .scroll(window: scroll.windowElement, start: scroll.start, target: scroll.target),
                        on: mac
                    )
                }
            }
            finish(result)
            if result == .done { await continueIfRequested(on: mac) }
        }
    }

    func approveSite(on mac: HostSessionController) async {
        guard case let .site(site) = phase, let request, currentMode == .review,
              !mac.ask.services.assistant.showOnly, canContinue(request, on: mac) else { return }
        guard mac.ask.services.preferences.permits(site.bundle),
              !mac.ask.services.preferences.guideOnly(site.bundle) else { return finish(.protectedApp) }
        let destination = request.link.map { "Visit " + $0.url.absoluteString } ?? request.words
        guard DesktopSite.resolve(destination, from: request.front) == site else { return finish(.changed) }
        phase = .acting
        if mac.ask.services.link.pending === request { mac.ask.services.link.opening = request }
        watch?.cancel()
        let result = await site.dispatch(from: request.front, on: mac, source: request.link, while: request.allowed)
        guard self.request === request else { return }
        switch result {
        case let .refused(end): finish(end)
        case let .arrived(front):
            if let end = refusal(for: front, on: mac, until: request.deadline) { return finish(end) }
            planFront = front
            appIcon = WindowAppIcon.source(processID: front.processID, bundleID: front.app.bundleID.value)
            watchForChanges(on: mac, until: request.deadline)
            let verified = await verifyPage(site.url, in: front, request: request, on: mac)
            guard self.request === request else { return }
            if let end = refusal(for: front, on: mac, until: request.deadline) { return finish(end) }
            mac.ask.services.preferences.activity.record(.browser, verified ? .confirmed : .sent)
            feedback = verified ? .loaded : .browser
            noteStep(request)
            finish(.done)
            if verified { await continueIfRequested(on: mac) }
        }
    }
}

extension DesktopAsk {
    func verifyPage(
        _ url: URL, in front: FrontApp, request: Request, on mac: HostSessionController
    ) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(8)
        let scope = Request(front, words: "")
        let valid = scope.permission(on: mac)
        let allowed = request.allowed
        let check: @Sendable () -> Bool = { valid() && allowed() && ContinuousClock.now < deadline }
        var ready = false
        var missing = 0
        while self.request === request, check(), refusal(for: front, on: mac, until: request.deadline) == nil {
            let state = await mac.accessibilityReader.pageState(for: url, in: front, while: check)
            guard check(), self.request === request else { return false }
            if state == .ready, ready { return true }
            ready = state == .ready
            missing = state == .unknown ? missing + 1 : 0
            if missing >= 7 { return false }
            guard await (try? Task.sleep(for: .milliseconds(180))) != nil else { return false }
        }
        return false
    }
}

extension DesktopAsk {
    func canCheckRow(_ row: DesktopReading.Row, on mac: HostSessionController) -> Bool {
        guard case let .reading(reading) = phase, reading.colors == nil, request?.visualSearch == true,
              mode == .review, currentMode == .read, explanation == nil, !reading.isPartial,
              !mac.ask.services.assistant.showOnly, !mac.ask.services.link.isPending,
              let request, !mac.ask.services.preferences.guideOnly(request.front.app.bundleID.value),
              request.inspection?.complete == true, !request.front.opensWebPages,
              reading.answer(words).rows.contains(row) else { return false }
        return reading.isImage || anchor(in: row, scan: request.inspection) != nil
    }

    private func anchor(in row: DesktopReading.Row, scan: WindowInspection?) -> WindowLabel? {
        for cell in row.cells {
            guard let label = scan?.uniqueLabel(cell.text), label.value.frame.intersects(cell.frame) else { continue }
            return label
        }
        return nil
    }

    func checkRow(_ row: DesktopReading.Row, on mac: HostSessionController) async {
        guard canCheckRow(row, on: mac), case let .reading(reading) = phase, let request,
              let scan = request.inspection, canContinue(request, on: mac) else { return }
        let valid = request.permission(on: mac, image: reading.isImage)
        let label = anchor(in: row, scan: scan)
        phase = .looking
        let answer = await request.read(on: mac, retry: false, labels: false)
        guard canContinue(request, on: mac) else { return }
        guard case let .read(look) = answer, scan.includes(look), look.reading.isComplete,
              !look.reading.hasWebContent, valid() else { return finish(.changed) }
        let controls = look.controls(in: row, beside: label)
        var visible: [ScreenControl] = []
        for control in controls.prefix(8) {
            guard canContinue(request, on: mac), valid() else { break }
            if case .ready = await mac.accessibilityReader.prepare(.press, on: control, of: look) {
                visible.append(control)
            }
        }
        let unchanged = await Task.detached {
            scan.isCurrent(while: valid) && label?.isCurrent(while: valid) != false
        }.value
        guard canContinue(request, on: mac) else { return }
        guard unchanged, valid(), mode == .review, !mac.ask.services.link.isPending,
              !mac.ask.services.assistant.showOnly, !mac.ask.services.preferences.guideOnly(
                  request.front.app.bundleID.value
              ) else { return finish(.changed) }
        guard !visible.isEmpty, controls.count <= 8 else {
            request.unmatchedRow = row.id
            phase = .reading(reading)
            return
        }
        request.look = look
        request.label = label
        request.inspection = nil
        currentMode = .review
        phase = .choose(visible, .exactName)
    }

    var canFindInWindow: Bool {
        canEdit && (currentMode == .review || currentMode == .show) && AskFinder.canNameButton(words)
            && !words.contains("://") && explicitMenuName == nil && skillAllows(.readWindow)
    }

    func findInWindow(on mac: HostSessionController) async {
        guard canFindInWindow, let planFront, availableTarget(on: mac) == planFront else { return }
        let target = DesktopReading.searchTerms(words)
        guard !target.isEmpty, retrySteps(on: mac) != nil, draftFront == planFront else { return }
        draftFront = nil
        currentMode = .read
        let step = Request(planFront, words: target)
        step.visualSearch = true
        request = step
        self.planFront = planFront
        words = target
        guard canContinue(step, on: mac) else { return }
        watchForChanges(on: mac, until: step.deadline)
        phase = .readConsent
    }

    func completedVisually(on mac: HostSessionController) {
        guard case .reading = phase, let request, request.visualSearch, !remaining.isEmpty,
              !mac.ask.services.assistant.showOnly, canContinue(request, on: mac) else { return }
        currentMode = .review
        feedback = .manual
        finish(.done)
    }
}

extension ScreenLook {
    fileprivate func controls(in row: DesktopReading.Row, beside label: WindowLabel?) -> [ScreenControl] {
        locatedControls.filter { item in
            guard item.kind == .button || item.kind == .tab, let frame = frame(of: item) else { return false }
            if let label { return Self.aligned(frame, with: label.value.frame) }
            return row.cells.contains { cell in
                item.name.localizedCaseInsensitiveCompare(cell.text) == .orderedSame
                    && frame.contains(CGPoint(x: cell.frame.midX, y: cell.frame.midY))
            }
        }
        .sorted { (frame(of: $0)?.minX ?? 0) < (frame(of: $1)?.minX ?? 0) }
    }

    static func aligned(_ box: CGRect, with row: CGRect) -> Bool {
        abs(row.midY - box.midY) <= min(10, max(row.height, box.height) / 2)
    }
}

@MainActor
@Observable
final class DesktopWindowPicture {
    private(set) var image: CGImage?
    private(set) var failed = false
    private(set) var loading = false
    private var version = UUID()
    private var expiry: Task<Void, Never>?

    func clear() {
        expiry?.cancel()
        expiry = nil
        version = UUID()
        failed = false
        image = nil
        loading = false
    }

    func take(
        on mac: HostSessionController,
        capture: DesktopLink.Capture = { area, app, valid in
            await DesktopImageReader.capture(area, front: app, limit: 460, while: valid)
        }
    ) async {
        let desktop = mac.ask.services.desktop
        guard !loading, desktop.canShowPicture(on: mac), let request = desktop.request else { return }
        clear()
        let current = version
        loading = true
        let permission = request.permission(on: mac, image: true)
        let reader = mac.accessibilityReader
        guard let scan = await reader.inspectWindow(
                  request.front,
                  readingText: false,
                  previewing: true,
                  while: permission
              ),
              let frame = scan.imageArea, scan.complete, current == version, permission(),
              let preview = await capture(frame, request.front, permission), current == version, permission(),
              let now = await reader.inspectWindow(
                  request.front,
                  readingText: false,
                  previewing: true,
                  while: permission
              ),
              now.sameWindow(as: scan), now.imageArea == frame, now.complete, current == version,
              desktop.canShowPicture(on: mac), desktop.request === request, permission() else {
            if version == current {
                failed = true
                loading = false
            }
            return
        }
        image = preview
        loading = false
        expiry = Task { [weak self] in
            for _ in 0 ..< 40 {
                guard await (try? Task.sleep(for: .milliseconds(250))) != nil,
                      self?.version == current else { return }
                guard permission() else { break }
            }
            if self?.version == current { self?.clear() }
        }
    }
}

extension DesktopAsk {
    func canShowPicture(on mac: HostSessionController) -> Bool {
        guard let request, !mac.ask.services.link.isPending, mac.screenRecordingChecker.isScreenRecordingGranted(),
              availableTarget(on: mac) == request.front, request.allowed() else { return false }
        switch phase {
        case .review, .show, .choose, .menuReview, .scroll, .label, .reading, .window(_, false): return true
        default: return false
        }
    }
}
