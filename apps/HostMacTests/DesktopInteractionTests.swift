import AppKit
import CoreProtocol
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("Pointing previews the control at the saved pointer and requires a separate click")
    func pointing() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        let desktop = mac.ask.services.desktop
        desktop.pointingAt = CGPoint(x: 101, y: 101)
        desktop.words = "What does this do?"
        await desktop.find(on: mac)
        guard case let .show(control, .exactName) = desktop.phase else {
            Issue.record("Expected guidance")
            return
        }
        #expect(control.name == "Preview")
        #expect(windows.pressed.isEmpty)
        desktop.reset()
        desktop.pointingAt = CGPoint(x: 101, y: 101)
        desktop.words = "Click this"
        await desktop.find(on: mac)
        #expect(windows.pressed.isEmpty)
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
        #expect(desktop.feedback == .unchanged)
        #expect(desktop.pointingAt == nil)
    }

    @Test("Excluding the app invalidates a pending request and blocks new dictation")
    func denyApp() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview"
        await desktop.find(on: mac)
        mac.ask.services.preferences.blocked["com.example.letter"] = "Letter"
        await desktop.approve(on: mac)
        #expect(desktop.phase == .ended(.protectedApp))
        #expect(windows.pressed.isEmpty)
        desktop.reset()
        desktop.dictate(on: mac, using: FakeDictationBackend())
        #expect(!desktop.draft.isRecording)
    }

    @Test("An optional wake phrase keeps unrelated transcripts out of the draft")
    func wakePhrase() throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.listening = .wake
        let desktop = mac.ask.services.desktop
        desktop.dictate(on: mac, using: FakeDictationBackend())
        defer { desktop.reset() }
        #expect(desktop.transcribe("private background conversation", final: true).isEmpty)
        #expect(desktop.transcribe("Hey Vetro, type", final: false) == "type")
        #expect(desktop.waitingForWake)
        #expect(desktop.transcribe("Hey, Vetro. Show Preview", final: true) == "Show Preview")
        #expect(!desktop.waitingForWake)
        #expect(desktop.transcribe("and stop", final: true) == "and stop")
        #expect(windows.pressed.isEmpty)
    }

    @Test("A model can suggest a bounded route and cannot invent a destination")
    func constrainedRoute() async throws {
        let mac = try makeMac(model: FixedAnswer("Read visible text in this window"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "read this report to me"
        await desktop.find(on: mac)
        guard case .suggestion = desktop.phase else {
            Issue.record("Missing route \(desktop.phase)")
            return
        }
        await desktop.acceptSuggestion(on: mac)
        #expect(desktop.phase == .readConsent)
        #expect(windows.pressed.isEmpty)
        desktop.reset()
        let untrusted = try makeMac(model: FixedAnswer("Menu Delete"))
        untrusted.turnAsk(true)
        let other = untrusted.ask.services.desktop
        other.words = "some other goal"
        await other.find(on: untrusted)
        #expect(other.phase == .ended(.nothingFound))
        other.reset()
    }

    @Test("Searching beyond the visible controls requires a reviewed scroll and preserves later steps")
    func lookFurther() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let bar = FakePart(role: "AXScrollBar", number: 0.5, frame: CGRect(x: 0, y: 10, width: 15, height: 360))
        let window = FakePart(
            role: "AXWindow",
            title: "List",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [bar]
        )
        windows.show([window])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Preview then New Tab"
        await desktop.find(on: mac)
        #expect(desktop.canLookFurther)
        await desktop.lookFurther(on: mac)
        #expect(desktop.phase == .scroll(0.5, 0.65))
        #expect(windows.state.withLock { $0.scrolls }.isEmpty)
        await desktop.approveScroll(on: mac)
        #expect(desktop.canEdit)
        desktop.edit(on: mac)
        #expect(try desktop.preview.get().steps.map(\.value) == ["Preview", "New Tab"])
        #expect(windows.state.withLock { $0.scrolls } == [0.65])
    }

    @Test("A delayed change is observed without sending a second press")
    func delayedResult() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview"
        await desktop.find(on: mac)
        windows.state.withLock { state in
            state.afterPress = { [windows] in
                Task {
                    try? await Task.sleep(for: .milliseconds(110))
                    windows.changeFirst([.window("Letter", [.button("Done")])])
                }
            }
        }
        defer { windows.state.withLock { $0.afterPress = nil } }
        await desktop.approve(on: mac)
        #expect(desktop.feedback == .changed)
        #expect(windows.pressed == ["Preview"])
    }
}

extension DesktopAskTests {
    @Test("An open Find bar skips the first step and only previews the next result once")
    func openFindBar() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        options.continuePlan = true
        options.recordTimings = true
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Paper", [
            FakePart(role: "AXTextField", title: "Find").placed(x: 10, y: 10),
            .button("Find Next").placed(x: 110, y: 10)
        ])])
        desktop.words = "Find “go then stop” in the document and show me the next match"
        await desktop.find(on: mac)
        #expect(desktop.number == 2 && desktop.total == 3)
        guard case .review(_, .type("go then stop"), .exactName) = desktop.phase else {
            Issue.record("Expected text review, got \(desktop.phase)")
            return
        }
        #expect(windows.state.withLock { $0.typed }.isEmpty)
        await desktop.approve(on: mac)
        #expect(desktop.number == 3 && desktop.remaining.isEmpty)
        guard case let .review(item, .press, .exactName) = desktop.phase else {
            Issue.record("Expected Find Next, got \(desktop.phase)")
            return
        }
        #expect(item.name == "Find Next")
        #expect(windows.pressed.isEmpty)
        #expect(windows.state.withLock { $0.typed } == ["Find: go then stop"])
        await desktop.approve(on: mac)
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["Find Next"])
        #expect(desktop.feedback == .unchanged)
        #expect(options.timings.count == 2)
    }

    @Test("Request timings forget the oldest sample and erase everything when switched off")
    func timings() {
        let preferences = DesktopPreferences(nil)
        preferences.record(.seconds(1))
        #expect(preferences.median == nil)
        preferences.recordTimings = true
        for number in 0 ... 20 { preferences.record(.milliseconds(number * 10)) }
        preferences.record(.seconds(123))
        #expect(preferences.timings.first == 10 && preferences.timings.last == 200)
        #expect(preferences.median == 105)
        preferences.recordTimings = false
        #expect(preferences.timings.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("Split wake words and a pause can start a review but cannot approve it")
    func splitWake() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desk = mac.ask.services.desktop
        defer { desk.reset() }
        let options = mac.ask.services.preferences
        options.previewSpeech = true
        options.listening = .wake
        let backend = FakeDictationBackend()
        desk.dictate(on: mac, using: backend)
        try await waitUntil { desk.draft.phase == .listening }
        let voice = try #require(backend.latestSession)
        voice.emit(.finalized("Not a request"))
        voice.emit(.finalized("Hey,"))
        voice.emit(.finalized("Vetro, okay, Preview"))
        try await waitUntil { desk.words == "Preview" }
        await desk.draft.stop()
        try await waitUntil { desk.isBusy }
        try await waitUntil { desk.phase != .looking }
        guard case .review = desk.phase else {
            Issue.record("Missing preview \(desk.phase)")
            return
        }
        #expect(windows.pressed.isEmpty)
    }

    @Test("Continuous dictation recovers the system input but never records again after the app changes")
    func deviceChange() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desk = mac.ask.services.desktop
        defer { desk.reset() }
        mac.ask.services.preferences.listening = .continuous
        let backend = FakeDictationBackend()
        desk.dictate(on: mac, using: backend)
        try await waitUntil { desk.draft.phase == .listening }
        let voice = try #require(backend.latestSession)
        voice.emit(.finalized("Preview"))
        voice.emit(.interrupted(.audioUnavailable))
        try await waitUntil { backend.openedMicrophoneCount == 2 }
        #expect(desk.words == "Preview")
        backend.latestSession?.emit(.interrupted(.audioUnavailable))
        try await waitUntil { desk.draft.phase == .preparing }
        front.front = nil
        try await waitUntil { !desk.draft.isRecording }
        #expect(backend.openedMicrophoneCount == 2)
        #expect(!desk.draft.isRecording && desk.words.isEmpty)
    }

    @Test("Loss of the target discards dictation even without a window observer", arguments: [false, true])
    func lostDictationTarget(recovering: Bool) async throws {
        let draft = AskDraft()
        let backend = FakeDictationBackend()
        let mac = try makeMac()
        let app = try #require(front.front)
        draft.start(with: backend, locale: .current, recoverAudio: recovering) {
            mac.frontmostAppObserver.frontApp() == app
        }
        defer { draft.clear() }
        try await waitUntil { draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Private draft"))
        try await waitUntil { draft.text == "Private draft" }
        if recovering {
            session.emit(.interrupted(.audioUnavailable))
            try await waitUntil { draft.phase == .preparing }
        }
        front.front = nil
        if !recovering { session.emit(.volatile("later")) }
        try await waitUntil { !draft.isRecording && session.cancelledCount > 0 }
        #expect(draft.text.isEmpty && draft.partial.isEmpty)
        #expect(backend.openedMicrophoneCount == 1 && session.cancelledCount == 1)
        draft.text = "New draft"
        #expect(!backend.isLastStartAuthorized && draft.text == "New draft")
    }
}

extension DesktopAskTests {
    @Test("Show Me in one app is enforced at approval and on a new request")
    func guideInApp() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desk = mac.ask.services.desktop
        defer { desk.reset() }
        desk.words = "Preview"
        await desk.find(on: mac)
        mac.ask.services.preferences.guided["com.example.letter"] = "Letter"
        await desk.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        desk.reset()
        desk.words = "Preview"
        await desk.find(on: mac)
        #expect(desk.currentMode == .show)
        await desk.approve(on: mac)
        #expect(windows.pressed.isEmpty)
    }

    @Test("History is opt-in and stores only time, action kind and outcome until expiry or clearing")
    func privateHistory() async throws {
        let key = "com.example.history.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let history = DesktopActivity(defaults)
        history.record(.control, .sent)
        #expect(history.items.isEmpty)
        history.retain(days: 7)
        history.record(.menu, .sent, at: .now.addingTimeInterval(-2 * 86400))
        history.record(.text, .confirmed)
        let loaded = DesktopActivity(defaults)
        #expect(loaded.items.map(\.kind) == [.text, .menu])
        loaded.retain(days: 1)
        #expect(loaded.items.map(\.kind) == [.text])
        for _ in 0 ..< 105 { loaded.record(.control, .sent) }
        #expect(loaded.items.count == 100)
        loaded.retain(days: 0)
        #expect(DesktopActivity(defaults).items.isEmpty)

        let mac = try makeMac()
        mac.turnAsk(true)
        let preferences = mac.ask.services.preferences
        preferences.activity.retain(days: 1)
        let desk = mac.ask.services.desktop
        desk.words = "Type “Private words” into Search"
        await desk.find(on: mac)
        await desk.approve(on: mac)
        let item = try #require(preferences.activity.items.first)
        #expect(item.kind == .text && item.result == .confirmed)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any]
        #expect(try Set(#require(json).keys) == ["kind", "date", "id", "result"])
    }

    @Test("A guarded menu path remains manual even when requested by title")
    func manualMenu() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Delete")])])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        let desk = mac.ask.services.desktop
        defer { desk.reset() }
        desk.words = "Menu Delete"
        await desk.find(on: mac)
        await desk.approveMenu(on: mac)
        #expect(menus.pressed.isEmpty)
        guard case .menus = desk.phase else {
            Issue.record("The menu path should remain visible")
            return
        }
    }
}

extension DesktopAskTests {
    @Test("The local model check uses sample data and the suggestion threshold survives a restart")
    func setupSample() async throws {
        let name = "Vetro.Model.Sample.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let assistant = AskAssistant(defaults: store)
        #expect(assistant.confidence == AskAssistant.standardConfidence)
        assistant.setConfidence(95)
        for bad in [0, 49, 100] { assistant.setConfidence(bad) }
        #expect(AskAssistant(defaults: store).confidence == 95)
        #expect(await AskAssistant.test(FixedAnswer("Today (button)")) == .ready)
        #expect(await AskAssistant.test(FixedAnswer("Next Month (button)")) == .uncertain)
        #expect(windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("A local voice command pauses, rechecks and cancels a step without speaking an approval")
    func commandControl() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desk = mac.ask.services.desktop
        defer { desk.reset() }
        let backend = FakeDictationBackend()
        desk.listenForCommands(on: mac, using: backend)
        #expect(!desk.commands.isRecording)
        desk.words = "Preview"
        await desk.find(on: mac)
        let first = try #require(desk.request)
        desk.listenForCommands(on: mac, using: backend)
        try await waitUntil { desk.commands.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Yes"))
        try await waitUntil { desk.missedCommand }
        #expect(desk.request === first && windows.pressed.isEmpty && desk.commands.text.isEmpty)
        session.emit(.finalized("Approve this step"))
        session.emit(.finalized("Pause."))
        try await waitUntil { desk.isPaused }
        #expect(desk.voiceEdge(hoveringApproval: true) == .unlit)
        #expect(!desk.missedCommand)
        #expect(desk.words == "Preview" && desk.commands.text.isEmpty)
        #expect(first.stop.isSet && windows.pressed.isEmpty)
        session.emit(.finalized("Resume"))
        try await waitUntil { desk.canPause }
        #expect(desk.request !== first)
        session.emit(.finalized("Stop!"))
        try await waitUntil { desk.phase == .ended(.stopped) }
        #expect(!desk.commands.isRecording && desk.commands.text.isEmpty)
        await desk.approve(on: mac)
        #expect(windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("An owner correction changes a spoken control name without rewriting text or adding steps")
    func spokenName() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let options = mac.ask.services.preferences
        options.spokenNames["pre view"] = "Preview"
        options.spokenNames["trick"] = "Preview then New Window"
        #expect(options.correcting("Click trick") == "Click trick")
        let literal = "Type “Click pre view” into Search"
        #expect(options.correcting(literal) == literal)
        #expect(options.correcting("Click pre view then Preview") == "Click pre view then Preview")
        let backend = FakeDictationBackend()
        desktop.dictate(on: mac, using: backend)
        try await waitUntil { desktop.draft.phase == .listening }
        let voice = try #require(backend.latestSession)
        voice.emit(.finalized("Click Pre View."))
        try await waitUntil { !desktop.words.isEmpty }
        await desktop.draft.stop()
        try await waitUntil { desktop.words == "Click Preview" }
        #expect(desktop.phase == .idle && windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("An exact menu title works without a prefix, even for a command that opens a sheet")
    func bareCommand() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Export as PDF…")])])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        let desk = mac.ask.services.desktop
        defer { desk.reset() }
        desk.words = "Export as PDF"
        await desk.find(on: mac)
        guard case let .menuReview(row) = desk.phase else {
            Issue.record("Expected exact menu review, got \(desk.phase)")
            return
        }
        #expect(row.command.title == "Export as PDF…")
        #expect(menus.pressed.isEmpty)
        #expect(try DesktopPlan.make("Press ⌘+").steps.first?.value == "Menu Zoom In")
        #expect(try DesktopPlan.make("Cmd+F").steps.first?.value == "Find")
        #expect(try DesktopPlan.make("Press Command Return").steps.first?.value == "Press Command Return")
    }
}

extension DesktopAskTests {
    @Test("A request for an editable draft can only select a field and never generates words")
    func startDraft() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let button = FakePart.button("Search").placed(x: 30, y: 60)
        let field = FakePart(role: "AXTextField", title: "Search").placed(x: 140, y: 60)
        windows.show([.window("Document", [button])])
        ask.words = "Add text to Search"
        await ask.find(on: mac)
        #expect(ask.phase == .ended(.nothingFound))
        ask.reset()
        windows.show([.window("Document", [button, field])])
        ask.words = "Enter text in the Search field"
        await ask.find(on: mac)
        guard case let .text(control, _) = ask.phase else {
            Issue.record("Expected a blank draft")
            return
        }
        #expect(control.kind == .field && ask.typed.isEmpty)
        ask.reviewText(on: mac)
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed.isEmpty })
        ask.typed = "city"
        ask.reviewText(on: mac)
        #expect(windows.state.withLock { $0.typed.isEmpty })
        await ask.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Search: city"])
        #expect(windows.pressed.isEmpty)
    }
}
