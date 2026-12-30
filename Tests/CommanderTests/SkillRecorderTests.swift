import AskEngine
import Commander
import Foundation
import Testing

@Suite("Watch-and-Learn Skill recorder and compiler")
struct SkillRecorderTests {
    private func notesEvent(
        _ kind: SkillDemonstrationEvent.Kind,
        hardware: Bool = true,
        secure: Bool = false,
        at timestamp: ContinuousClock.Instant = .now
    ) -> SkillDemonstrationEvent {
        SkillDemonstrationEvent(
            appBundleID: "com.apple.Notes",
            appName: "Notes",
            kind: kind,
            isHardwareInput: hardware,
            isSecureField: secure,
            timestamp: timestamp
        )
    }

    @Test("Recorder skips synthetic, protected, Secure Input, and guarded events [prop:voice-skill-recorder-safe]")
    func safetyFilters() {
        var session = SkillRecorderSession()
        let start = ContinuousClock.now
        #expect(session.record(notesEvent(.press(name: "Preview"), hardware: false, at: start)) == .skippedSynthetic)
        #expect(session.record(SkillDemonstrationEvent(
            appBundleID: "com.apple.keychainaccess",
            appName: "Keychain Access",
            kind: .press(name: "Preview"),
            isHardwareInput: true,
            timestamp: start
        )) == .skippedProtectedApp)
        #expect(session.record(notesEvent(
            .typeText(field: "Search", text: "secret"),
            secure: true,
            at: start
        )) == .skippedSecureField)
        #expect(session.record(notesEvent(.press(name: "Delete"), at: start)) == .skippedGuardedControl)
        #expect(session.record(notesEvent(.turnSwitch(name: "Send", on: true), at: start)) == .skippedGuardedControl)
        #expect(session.eventCount == 0)
        #expect(session.skippedSyntheticCount == 1)
        #expect(session.skippedProtectedCount == 1)
        #expect(session.skippedSecureCount == 1)
        #expect(session.skippedGuardedCount == 2)
    }

    @Test("Recorder compacts consecutive scrolls and typing and extracts shared slots [prop:voice-skill-slots]")
    func compactionAndSlotExtraction() throws {
        var session = SkillRecorderSession()
        let t0 = ContinuousClock.now
        let events: [SkillDemonstrationEvent] = [
            notesEvent(.openApp, at: t0),
            notesEvent(.openApp, at: t0),
            notesEvent(.typeText(field: "Search", text: "Q3"), at: t0),
            notesEvent(.typeText(field: "Search", text: "Q3 Budget"), at: t0 + .milliseconds(100)),
            notesEvent(.scroll(down: true), at: t0 + .milliseconds(200)),
            notesEvent(.scroll(down: true), at: t0 + .milliseconds(500)),
            notesEvent(.typeText(field: "Title", text: "q3 budget"), at: t0 + .milliseconds(700)),
            notesEvent(.press(name: "Preview"), at: t0 + .milliseconds(900))
        ]
        for event in events {
            #expect(session.record(event) == .recorded)
        }

        let draft = session.makeDraft(named: "Morning Review")
        #expect(draft.steps.count == 5)
        #expect(draft.slots.count == 1)
        #expect(draft.slots.first?.name == "search")
        #expect(draft.slots.first?.occurrenceCount == 2)

        let compiled = try SkillCompiler.compile(draft)
        let jsonText = try #require(String(bytes: compiled.jsonData, encoding: .utf8))
        #expect(!jsonText.localizedCaseInsensitiveContains("Q3 Budget"))
        #expect(jsonText.contains("{search}"))
        #expect(try Skill(json: compiled.jsonData) == compiled.skill)

        let book = SkillBook([compiled.skill])
        let front = FrontPlace(name: "Finder", bundleID: "com.apple.finder")
        let run = try #require(book.run(for: "morning review Roadmap", front: front))
        #expect(run.calls == [
            .openApp("Notes"),
            .type("Roadmap", field: "Search"),
            .scroll(down: true),
            .type("Roadmap", field: "Title"),
            .press("Preview")
        ])
    }

    @Test("Incremental flushed chunks concatenate instead of replacing earlier typing")
    func incrementalChunksPreserveEarlierTyping() {
        let t0 = ContinuousClock.now
        var incremental = SkillRecorderSession()
        #expect(incremental.record(SkillDemonstrationEvent(
            appBundleID: "com.apple.Notes",
            appName: "Notes",
            kind: .typeText(field: "Search", text: "Q3 "),
            isHardwareInput: true,
            isIncremental: true,
            timestamp: t0
        )) == .recorded)
        #expect(incremental.record(SkillDemonstrationEvent(
            appBundleID: "com.apple.Notes",
            appName: "Notes",
            kind: .typeText(field: "Search", text: "Budget"),
            isHardwareInput: true,
            isIncremental: true,
            timestamp: t0 + .milliseconds(100)
        )) == .recorded)
        #expect(incremental.record(SkillDemonstrationEvent(
            appBundleID: "com.apple.Notes",
            appName: "Notes",
            kind: .typeText(field: "Title", text: "Q3 Budget"),
            isHardwareInput: true,
            isIncremental: true,
            timestamp: t0 + .milliseconds(200)
        )) == .recorded)
        let incrementalDraft = incremental.makeDraft(named: "Chunked")
        #expect(incrementalDraft.steps.count == 2 && incrementalDraft.slots.count == 1)
        #expect(incrementalDraft.slots.first?.occurrenceCount == 2)

        var separate = SkillRecorderSession()
        let firstField = UUID()
        let secondField = UUID()
        #expect(separate.record(SkillDemonstrationEvent(
            appBundleID: "com.apple.Notes",
            appName: "Notes",
            kind: .typeText(field: "Search", text: "alpha"),
            isHardwareInput: true,
            isIncremental: true,
            typingSessionID: firstField,
            timestamp: t0
        )) == .recorded)
        #expect(separate.record(SkillDemonstrationEvent(
            appBundleID: "com.apple.Notes",
            appName: "Notes",
            kind: .typeText(field: "Search", text: "beta"),
            isHardwareInput: true,
            isIncremental: true,
            typingSessionID: secondField,
            timestamp: t0 + .milliseconds(100)
        )) == .recorded)
        let separateDraft = separate.makeDraft(named: "Distinct Fields")
        #expect(separateDraft.steps.count == 2 && separateDraft.slots.count == 2)
    }

    @Test("Recorder rejects a fourth distinct slot immediately and compiler rejects inconsistent drafts")
    func slotLimitAppTransitionsAndTriggerConsistency() {
        var session = SkillRecorderSession()
        #expect(session.record(notesEvent(.typeText(field: "First", text: "alpha"))) == .recorded)
        #expect(session.record(notesEvent(.typeText(field: "Second", text: "beta"))) == .recorded)
        #expect(session.record(notesEvent(.typeText(field: "Third", text: "gamma"))) == .recorded)
        #expect(session.record(notesEvent(.typeText(field: "Fourth", text: "alpha"))) == .recorded)
        #expect(session.record(notesEvent(.typeText(field: "Fourth", text: "delta"))) == .skippedSlotLimit)
        #expect(session.skippedSlotLimitCount == 1)
        #expect(session.makeDraft(named: "Three Slots").steps.count == 4)

        var mismatchedPhrase = session.makeDraft(named: "Three Slots")
        mismatchedPhrase.triggerPhrase = "custom phrase {first}"
        #expect(throws: SkillProblem.phrase("custom phrase {first}")) {
            _ = try SkillCompiler.compile(mismatchedPhrase)
        }

        let missingSecondOpen = SkillDraft(
            name: "Two Apps",
            triggerPhrase: "two apps",
            steps: [
                SkillDraftStep(
                    appBundleID: "com.apple.Notes",
                    appName: "Notes",
                    action: .openApp(bundleID: "com.apple.Notes", appName: "Notes")
                ),
                SkillDraftStep(appBundleID: "com.apple.Notes", appName: "Notes", action: .press(name: "Preview")),
                SkillDraftStep(appBundleID: "com.apple.finder", appName: "Finder", action: .press(name: "Details"))
            ],
            slots: []
        )
        #expect(throws: SkillProblem.step("Click Details")) {
            _ = try SkillCompiler.compile(missingSecondOpen)
        }

        let missingFirstOpen = SkillDraft(
            name: "Two Apps",
            triggerPhrase: "two apps",
            steps: [
                SkillDraftStep(appBundleID: "com.apple.Notes", appName: "Notes", action: .press(name: "Preview")),
                SkillDraftStep(
                    appBundleID: "com.apple.finder",
                    appName: "Finder",
                    action: .openApp(bundleID: "com.apple.finder", appName: "Finder")
                ),
                SkillDraftStep(appBundleID: "com.apple.finder", appName: "Finder", action: .press(name: "Details"))
            ],
            slots: []
        )
        #expect(throws: SkillProblem.step("Click Preview")) {
            _ = try SkillCompiler.compile(missingFirstOpen)
        }
    }

    @Test("WatchLearnCommand parses triggers and preserves dictation protection")
    func voiceTriggerParsing() {
        #expect(WatchLearnCommand.parse("Watch this and learn") == .start)
        #expect(WatchLearnCommand.parse("Please watch me and learn.") == .start)
        #expect(WatchLearnCommand.parse("Done, call it Weekly Triage") == .finish(name: "Weekly Triage"))
        #expect(WatchLearnCommand.parse("Finish recording save as \"Daily Sync\"") == .finish(name: "Daily Sync"))
        #expect(WatchLearnCommand.parse("Cancel recording") == .cancel)
        #expect(WatchLearnCommand.parse("Now type watch this and learn") == nil)
        #expect(WatchLearnCommand.parse("Dictate done call it report") == nil)
        #expect(WatchLearnCommand.parse("Click Preview") == nil)

        var session = SkillRecorderSession()
        #expect(session.record(notesEvent(.press(name: "Preview"))) == .recorded)
        let conflicting = session.makeDraft(named: "Save This As PDF")
        #expect(throws: SkillProblem.phrase("save this as pdf")) {
            _ = try SkillCompiler.compile(conflicting)
        }
        var slotted = SkillRecorderSession()
        #expect(slotted.record(notesEvent(.typeText(field: "Format", text: "PDF"))) == .recorded)
        var slottedDraft = slotted.makeDraft(named: "Export")
        slottedDraft.triggerPhrase = "save this as {format}"
        #expect(throws: SkillProblem.phrase("save this as {format}")) {
            _ = try SkillCompiler.compile(slottedDraft)
        }
    }

    @Test("Non-Latin workflow names compile with deterministic ASCII fallback identifiers")
    func nonLatinWorkflowNamesCompileWithFallbackID() throws {
        var session = SkillRecorderSession()
        #expect(session.record(notesEvent(.press(name: "Preview"))) == .recorded)
        var draft = session.makeDraft(named: "朝の準備")
        draft.triggerPhrase = "朝の準備"
        let compiled = try SkillCompiler.compile(draft)
        #expect(compiled.skill.name == "朝の準備")
        #expect(compiled.skill.id.hasPrefix("learned-workflow-"))
        #expect(try Skill(json: compiled.jsonData) == compiled.skill)

        var secondDraft = session.makeDraft(named: "夜の準備")
        secondDraft.triggerPhrase = "夜の準備"
        let second = try SkillCompiler.compile(secondDraft)
        #expect(second.skill.id != compiled.skill.id)
        #expect(!compiled.skill.tasks[0].id.isEmpty)

        let longApps = (1 ... 4).map { idx in
            (
                bundleID: "com.example.longapp\(idx)",
                name: "Long Workspace Application Number \(idx) Studio Edition"
            )
        }
        let multiSteps = longApps.flatMap { app in
            [
                SkillDraftStep(
                    appBundleID: app.bundleID,
                    appName: app.name,
                    action: .openApp(bundleID: app.bundleID, appName: app.name)
                ),
                SkillDraftStep(appBundleID: app.bundleID, appName: app.name, action: .press(name: "Preview"))
            ]
        }
        let multiDraft = SkillDraft(
            name: "Long Multi App",
            triggerPhrase: "long multi app",
            steps: multiSteps,
            slots: []
        )
        let compiledMulti = try SkillCompiler.compile(multiDraft)
        #expect(compiledMulti.skill.summary.count <= 160)
        #expect(try Skill(json: compiledMulti.jsonData) == compiledMulti.skill)
    }
}
