import AccessibilityReader
import AppKit
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation
import Observation

@MainActor
@Observable
final class DesktopSkillRecorder {
    enum State: Equatable {
        case idle
        case recording(steps: Int, skippedSensitive: Int, lastStep: String?)
        case reviewing(SkillDraft)
    }

    enum HardwareInput {
        case mouseDown(source: Int64, point: CGPoint)
        case mouseUp(source: Int64, point: CGPoint)
        case keyDown(source: Int64, keyCode: UInt16, characters: String?, hasShortcutModifiers: Bool)
        case scroll(source: Int64, down: Bool)
    }

    enum ReviewError: Error, Equatable {
        case problem(String)
        case duplicateID(String)
        case invalidSteps
        case wrongAppName(String)

        var message: String {
            switch self {
            case let .problem(text): text
            case let .duplicateID(name): "A skill named “\(name)” already exists. Choose a different name."
            case .invalidSteps: "One or more recorded steps cannot be verified as single steps."
            case let .wrongAppName(name): "The app name “\(name)” does not match the installed app."
            }
        }
    }

    private(set) var state = State.idle
    private(set) var hasBufferedTyping = false
    private(set) var isFinishing = false
    var saveError: String?
    var session = SkillRecorderSession()
    var lastBundleID: String?
    var lastStepSummary: String?
    var recordingGeneration: UInt64 = 0
    var activeTypingTarget: ActiveTypingTarget?
    var typingLine = TypingLineBuffer()
    var typingBuffer: String {
        get { typingLine.text }
        set { typingLine = TypingLineBuffer(text: newValue) }
    }

    var pendingSwitch: PendingSwitch?
    private var slotTemplate = ""
    @ObservationIgnored var inputQueue: [QueuedInput] = []
    @ObservationIgnored var inputDrainTask: Task<Void, Never>?
    @ObservationIgnored var securityWatch: Task<Void, Never>?

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    var isReviewing: Bool {
        if case .reviewing = state { return true }
        return false
    }

    var isActive: Bool { state != .idle }

    var canFinishRecording: Bool {
        guard case let .recording(steps, _, _) = state, !isFinishing else { return false }
        return steps > 0 || hasBufferedTyping || inputDrainTask != nil || !inputQueue.isEmpty
    }

    var draft: SkillDraft? {
        if case let .reviewing(draft) = state { return draft }
        return nil
    }

    @discardableResult
    func start(on mac: HostSessionController) -> Bool {
        let desktop = mac.ask.services.desktop
        guard canRecord(on: mac), !desktop.isBusy, desktop.remaining.isEmpty else {
            desktop.talk.notice = .missed("Finish or stop the current request before recording a skill.")
            return false
        }
        resetRecordingState()
        state = .recording(steps: 0, skippedSensitive: 0, lastStep: nil)
        startSecurityWatch(on: mac)
        desktop.talk.notice = nil
        return true
    }

    func cancel() {
        resetRecordingState()
        state = .idle
    }

    @discardableResult
    func recordDemonstrationEvent(
        _ event: SkillDemonstrationEvent,
        on mac: HostSessionController
    ) -> SkillRecordingOutcome {
        guard isRecording else { return .skippedSynthetic }
        guard canRecord(on: mac) else {
            abortForSecurityBoundary(on: mac)
            return .skippedProtectedApp
        }
        let prefs = mac.ask.services.preferences
        let outcome = session.record(event) { prefs.permits($0) }
        if outcome == .recorded {
            lastBundleID = event.appBundleID
            lastStepSummary = Self.summary(for: event)
        } else if outcome == .skippedSlotLimit {
            mac.ask.services.desktop.talk.notice = .missed(
                "A skill can hold at most \(SkillRecorderSession.maxSlots) spoken placeholders."
            )
        }
        refreshRecordingState()
        return outcome
    }

    @discardableResult
    func finishForReview(named rawName: String, on mac: HostSessionController) async -> Bool {
        guard isRecording, !isFinishing else { return false }
        guard canRecord(on: mac) else {
            abortForSecurityBoundary(on: mac)
            return false
        }
        let generation = recordingGeneration
        isFinishing = true
        await drainHardwareInput()
        guard recordingGeneration == generation, isRecording else { return false }
        guard canRecord(on: mac) else {
            abortForSecurityBoundary(on: mac)
            return false
        }
        flushTypingBuffer(on: mac)
        guard isRecording else { return false }
        let draft = session.makeDraft(named: rawName)
        let skipped = draft.skippedSensitiveCount
        let skippedSlots = draft.skippedSlotLimitCount
        resetRecordingState()
        guard !draft.steps.isEmpty else {
            state = .idle
            let note = skipped > 0
                ? "No safe steps were recorded. Vetro skipped \(skipped) sensitive or protected action(s)."
                : "No steps were recorded yet."
            mac.ask.services.desktop.talk.notice = .missed(note)
            return false
        }
        slotTemplate = Self.makeSlotTemplate(from: draft.triggerPhrase, slots: draft.slots)
        state = .reviewing(draft)
        if skippedSlots > 0 {
            mac.ask.services.desktop.talk.notice = .missed(
                "Skipped \(skippedSlots) typed step(s) past the \(SkillRecorderSession.maxSlots)-placeholder limit."
            )
        } else {
            mac.ask.services.desktop.talk.notice = nil
        }
        return true
    }

    func updateDraft(_ edit: (inout SkillDraft) -> Void) {
        guard case var .reviewing(draft) = state else { return }
        edit(&draft)
        saveError = nil
        state = .reviewing(draft)
    }

    func updateTriggerPhrase(_ phrase: String) {
        updateDraft { draft in
            draft.triggerPhrase = phrase
            slotTemplate = Self.syncSlotTemplate(from: phrase, previous: slotTemplate, slots: draft.slots)
        }
    }

    func renameSlot(id: String, to newName: String) {
        updateDraft { draft in
            guard let idx = draft.slots.firstIndex(where: { $0.id == id }) else { return }
            draft.slots[idx].name = newName
            if !slotTemplate.isEmpty {
                draft.triggerPhrase = Self.renderSlotTemplate(slotTemplate, slots: draft.slots)
            }
        }
    }

    func removeStep(id: UUID) {
        updateDraft { draft in
            draft.steps.removeAll { $0.id == id }
            let activeSlotIDs = Set(draft.steps.compactMap { step -> String? in
                if case let .typeSlot(slotID, _) = step.action { return slotID }
                return nil
            })
            let removedSlots = draft.slots.filter { !activeSlotIDs.contains($0.id) }
            draft.slots.removeAll { !activeSlotIDs.contains($0.id) }
            guard !removedSlots.isEmpty else { return }
            for removed in removedSlots {
                slotTemplate = slotTemplate.replacingOccurrences(of: Self.slotMarker(removed.id), with: "")
            }
            let raw = slotTemplate.isEmpty
                ? removedSlots.reduce(draft.triggerPhrase) { phrase, removed in
                    phrase.replacingOccurrences(of: "{\(removed.name)}", with: "")
                }
                : Self.renderSlotTemplate(slotTemplate, slots: draft.slots)
            let cleaned = Self.cleanTriggerPhrase(raw, name: draft.name, slots: draft.slots)
            draft.triggerPhrase = cleaned
            slotTemplate = Self.makeSlotTemplate(from: cleaned, slots: draft.slots)
        }
    }

    func draftApps(for draft: SkillDraft) -> [Skill.App] {
        var byBundle: [String: String] = [:]
        for step in draft.steps {
            byBundle[step.appBundleID] = step.appName
        }
        return byBundle.sorted { $0.key < $1.key }.map { Skill.App($0.key, name: $0.value) }
    }

    func previewCompilation(skills: DesktopSkills) -> Result<CompiledSkill, ReviewError> {
        let existingIDs = Set(skills.all.map(\.id) + skills.changed)
        return previewCompilation(existingIDs: existingIDs)
    }

    func previewCompilation(existingIDs: Set<String> = []) -> Result<CompiledSkill, ReviewError> {
        guard case let .reviewing(draft) = state else { return .failure(.invalidSteps) }
        do throws(SkillProblem) {
            let compiled = try SkillCompiler.compile(draft)
            if existingIDs.contains(compiled.skill.id) {
                return .failure(.duplicateID(compiled.skill.name))
            }
            if let wrong = compiled.skill.apps.first(where: { SkillAppName($0).isWrong }) {
                return .failure(.wrongAppName(wrong.name))
            }
            guard DesktopSkills.keepsItsSteps(compiled.skill) else {
                return .failure(.invalidSteps)
            }
            return .success(compiled)
        } catch {
            return .failure(.problem(error.message))
        }
    }

    @discardableResult
    func saveReviewed(hand: DesktopHand, on mac: HostSessionController) -> Bool {
        let desktop = mac.ask.services.desktop
        guard hand.source != .program else {
            desktop.talk.notice = .notByHand
            return false
        }
        guard canRecord(on: mac), case .reviewing = state else { return false }
        let skills = mac.ask.services.skills
        switch previewCompilation(skills: skills) {
        case let .failure(error):
            saveError = error.message
            return false
        case let .success(compiled):
            mac.interruptAsk(.stopped)
            skills.add(compiled.skill, from: compiled.jsonData)
            if let failure = skills.failure {
                saveError = failure
                return false
            }
            guard skills.added.contains(where: { $0.id == compiled.skill.id }) else {
                saveError = "Vetro could not verify the saved skill."
                return false
            }
            cancel()
            desktop.talk.notice = .missed(
                "Saved skill “\(compiled.skill.name)”. Say “\(compiled.triggerPhrase)” to run it."
            )
            return true
        }
    }

    func resetRecordingState() {
        recordingGeneration &+= 1
        isFinishing = false
        inputDrainTask?.cancel()
        inputDrainTask = nil
        inputQueue.removeAll()
        securityWatch?.cancel()
        securityWatch = nil
        session = SkillRecorderSession()
        lastBundleID = nil
        lastStepSummary = nil
        activeTypingTarget = nil
        typingBuffer = ""
        hasBufferedTyping = false
        pendingSwitch = nil
        slotTemplate = ""
        saveError = nil
    }

    func refreshRecordingState() {
        hasBufferedTyping = !typingBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard isRecording else { return }
        let skipped = session.skippedProtectedCount + session.skippedSecureCount + session.skippedGuardedCount
        state = .recording(steps: session.eventCount, skippedSensitive: skipped, lastStep: lastStepSummary)
    }

    func canRecord(on mac: HostSessionController) -> Bool {
        mac.ask.isOn && mac.activeSessionID == nil && mac.currentInputBlock == nil
            && !mac.ask.services.link.isPending
    }

    func abortForSecurityBoundary(on mac: HostSessionController) {
        let wasRecording = isRecording
        cancel()
        if wasRecording {
            mac.ask.services.desktop.talk.notice = .missed("Skill recording stopped for privacy.")
        }
    }

    func startSecurityWatch(on mac: HostSessionController) {
        securityWatch?.cancel()
        securityWatch = Task { [weak self, weak mac] in
            defer { self?.securityWatch = nil }
            while await (try? Task.sleep(for: .milliseconds(150))) != nil {
                guard !Task.isCancelled, let self, let mac, self.isActive else { return }
                if !self.canRecord(on: mac),
                   self.isRecording || !mac.ask.isOn || mac.activeSessionID != nil {
                    self.abortForSecurityBoundary(on: mac)
                    return
                }
            }
        }
    }
}

extension DesktopSkillRecorder {
    struct QueuedKey {
        let front: FrontApp
        let field: AccessibilityElement?
        let keyCode: UInt16
        let characters: String?
        let hasShortcutModifiers: Bool
    }

    enum QueuedInput {
        case mouseDown(front: FrontApp, point: CGPoint, target: AccessibilityReader.ImmediateClickTarget?)
        case mouseUp(front: FrontApp, point: CGPoint)
        case keyDown(QueuedKey)
        case scroll(front: FrontApp, down: Bool)
        case rejectedProtected
        case rejectedSecure
    }

    struct ActiveTypingTarget {
        let sessionID = UUID()
        let bundleID: String
        let appName: String
        let fieldName: String
        let element: AccessibilityElement
    }

    struct PendingSwitch {
        let generation: UInt64
        let front: FrontApp
        let element: AccessibilityElement
        let name: String
        let frame: CGRect
        let beforeIsOn: Bool?
    }
}

private extension DesktopSkillRecorder {
    static func slotMarker(_ id: String) -> String {
        "\u{FFFC}\(id)\u{FFFC}"
    }

    static func makeSlotTemplate(from phrase: String, slots: [SkillSlotDraft]) -> String {
        syncSlotTemplate(from: phrase, previous: "", slots: slots)
    }

    static func syncSlotTemplate(from phrase: String, previous: String, slots: [SkillSlotDraft]) -> String {
        let nonEmpty = slots.filter { !$0.name.isEmpty }
        guard Set(nonEmpty.map(\.name)).count == nonEmpty.count else { return "" }
        var template = phrase
        for slot in nonEmpty {
            template = template.replacingOccurrences(of: "{\(slot.name)}", with: slotMarker(slot.id))
        }
        let emptySlots = slots.filter(\.name.isEmpty)
        let orderedEmpty = emptySlots.sorted { lhs, rhs in
            let leftPos = previous.range(of: slotMarker(lhs.id))?.lowerBound
            let rightPos = previous.range(of: slotMarker(rhs.id))?.lowerBound
            switch (leftPos, rightPos) {
            case let (left?, right?): return left < right
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return false
            }
        }
        for slot in orderedEmpty {
            if let range = template.range(of: "{}") {
                template.replaceSubrange(range, with: slotMarker(slot.id))
            }
        }
        return template
    }

    static func renderSlotTemplate(_ template: String, slots: [SkillSlotDraft]) -> String {
        var rendered = template
        for slot in slots {
            rendered = rendered.replacingOccurrences(of: slotMarker(slot.id), with: "{\(slot.name)}")
        }
        return rendered
    }

    static func summary(for event: SkillDemonstrationEvent) -> String {
        switch event.kind {
        case .openApp: "Open \(event.appName)"
        case let .press(name): "Click \(name)"
        case let .turnSwitch(name, on): "\(on ? "Turn on" : "Turn off") \(name)"
        case let .typeText(field, _): field.map { "Type into \($0)" } ?? "Type text"
        case let .scroll(down): down ? "Scroll down" : "Scroll up"
        }
    }

    static func cleanTriggerPhrase(_ raw: String, name: String, slots: [SkillSlotDraft]) -> String {
        let collapsed = raw
            .replacing(/\s+and\s+and\s+/.ignoresCase(), with: " and ")
            .replacing(/\s+and\s*$/.ignoresCase(), with: "")
            .replacing(/^\s*and\s+/.ignoresCase(), with: "")
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = collapsed.replacing(/\{[^}]*\}/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.isEmpty {
            return SkillRecorderSession.defaultTriggerPhrase(name: name, slots: slots)
        }
        return collapsed
    }
}

extension DesktopAsk {
    func toggleWatchAndLearn(on mac: HostSessionController, hand: DesktopHand) {
        guard hand.source != .program else {
            talk.notice = .notByHand
            return
        }
        if talk.recorder.isRecording {
            Task {
                _ = await talk.recorder.finishForReview(named: "", on: mac)
                mac.ask.services.panel.show(mac)
            }
        } else if talk.recorder.isReviewing {
            mac.ask.services.panel.show(mac)
        } else if talk.recorder.start(on: mac) {
            mac.ask.services.panel.show(mac)
        }
    }

    func handleWatchLearnCommand(_ text: String, on mac: HostSessionController) async -> Bool {
        guard let command = WatchLearnCommand.parse(text) else {
            if talk.recorder.isRecording, AskFinder.isHalting(text) {
                talk.recorder.cancel()
                talk.notice = .missed("Skill recording discarded.")
                words = ""
                return true
            }
            if talk.recorder.isReviewing, Self.isConsent(text) || text.lowercased().contains("save skill") {
                talk.notice = .approveByHand
                words = ""
                return true
            }
            return talk.recorder.isRecording
        }
        words = ""
        switch command {
        case .start:
            if !talk.recorder.isRecording {
                if talk.recorder.isReviewing { talk.recorder.cancel() }
                if talk.recorder.start(on: mac) { mac.ask.services.panel.show(mac) }
            }
            return true
        case let .finish(name):
            guard talk.recorder.isRecording else {
                talk.notice = .missed("Vetro is not currently recording a skill.")
                return true
            }
            if await talk.recorder.finishForReview(named: name, on: mac) {
                mac.ask.services.panel.show(mac)
            }
            return true
        case .cancel:
            if talk.recorder.isActive {
                talk.recorder.cancel()
                talk.notice = .missed("Skill recording discarded.")
            }
            return true
        }
    }
}
