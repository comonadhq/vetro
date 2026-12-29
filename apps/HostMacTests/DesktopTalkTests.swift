import AskEngine
import Commander
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    private func say(_ words: String, to desktop: DesktopAsk, on mac: HostSessionController) async {
        await desktop.take(utterance: words, on: mac)
    }

    private func pressed(_ name: String, in desktop: DesktopAsk) -> Bool {
        if case let .review(control, .press, .exactName) = desktop.phase { control.name == name } else { false }
    }

    @Test("A spoken correction changes the open review and nothing runs before the hand [control:desktop-talk-correct]")
    func spokenCorrection() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100)
        ])])
        await say("Click Preview.", to: desktop, on: mac)
        #expect(pressed("Preview", in: desktop))
        await say("No, Next Page", to: desktop, on: mac)
        #expect(pressed("Next Page", in: desktop))
        #expect(windows.pressed.isEmpty)
        #expect(desktop.talk.conversation.turns.map(\.said) == ["Click Preview.", "No, Next Page"])
        #expect(desktop.talk.conversation.turns.last?.understood == "Press Next Page")
        #expect(desktop.talk.conversation.turns.first?.result == .changed)
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["Next Page"])
        #expect(desktop.talk.conversation.turns.last?.result != nil)
        await say("do that again", to: desktop, on: mac)
        #expect(pressed("Next Page", in: desktop))
        #expect(windows.pressed == ["Next Page"])
    }

    @Test("A correction of one step keeps the later steps [control:desktop-talk-later-steps]")
    func correctionKeepsLaterSteps() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100),
            FakePart(role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 240, width: 90, height: 20))
        ])])
        await say("Preview then Search", to: desktop, on: mac)
        #expect(pressed("Preview", in: desktop))
        await say("no, Next Page", to: desktop, on: mac)
        #expect(pressed("Next Page", in: desktop))
        #expect(desktop.remaining.map(\.value) == ["Search"])
        await say("open the archive", to: desktop, on: mac)
        #expect(desktop.remaining.isEmpty)
        #expect(windows.pressed.isEmpty)
    }

    @Test("“And then” adds a step to the open request [control:desktop-talk-append]")
    func append() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await say("Click Preview", to: desktop, on: mac)
        await say("and then put this window on the left", to: desktop, on: mac)
        #expect(pressed("Preview", in: desktop))
        #expect(desktop.remaining.map(\.value) == ["Tile window left"] && desktop.total == 2)
        #expect(desktop.talk.conversation.turns.count == 1)
        await say("and undo everything", to: desktop, on: mac)
        #expect(windows.pressed.isEmpty)
    }

    @Test("No voice approves a step [control:desktop-talk-consent]", arguments: [
        "yes", "Approve.", "do it", "go ahead", "Yes, please!", "confirm", "approve step", "continue"
    ])
    func voiceNeverApproves(_ words: String) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await say("Preview then Search", to: desktop, on: mac)
        await say(words, to: desktop, on: mac)
        #expect(pressed("Preview", in: desktop))
        #expect(desktop.talk.notice == .approveByHand)
        #expect(windows.pressed.isEmpty)
        await say("some words from the radio", to: desktop, on: mac)
        #expect(pressed("Preview", in: desktop))
        await say("stop", to: desktop, on: mac)
        #expect(!desktop.isBusy && desktop.remaining.isEmpty)
        #expect(windows.pressed.isEmpty)
    }

    @Test("Only a hand on this Mac approves, after the card had time to show [control:desktop-talk-hand]")
    func hand() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(desktop.awaitsApproval)
        await desktop.approveByHand(DesktopHand(.hardware), on: mac, desktop.approveShown)
        #expect(windows.pressed.isEmpty)
        desktop.talk.changedAt = .now - DesktopTalk.rest
        await desktop.approveByHand(DesktopHand(.program), on: mac, desktop.approveShown)
        #expect(windows.pressed.isEmpty)
        #expect(desktop.talk.notice == .notByHand)
        await desktop.approveByHand(DesktopHand(.hardware), on: mac, desktop.approveShown)
        #expect(windows.pressed == ["Preview"])
    }

    @Test("Spoken text stays whole in one step and waits for approval [control:desktop-talk-typing]")
    func spokenText() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await say("Type open Notes then press Send in search.", to: desktop, on: mac)
        guard case let .review(field, .type(text), .exactName) = desktop.phase else {
            Issue.record("No text review, found \(desktop.phase)")
            return
        }
        #expect(field.name == "Search" && text == "open Notes then press Send")
        #expect(desktop.remaining.isEmpty && windows.pressed.isEmpty)
        #expect(windows.state.withLock { $0.typed }.isEmpty)
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Search: open Notes then press Send"])
        #expect(windows.pressed.isEmpty)
    }

    @Test("The preview is the exact text, and an edit of it is what goes in [control:desktop-talk-exact]")
    func exactText() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await say("Fill the search field with free.", to: desktop, on: mac)
        #expect(desktop.reviewedText == "free")
        desktop.talk.changedAt = .now - DesktopTalk.rest
        desktop.retype("3.")
        #expect(desktop.reviewedText == "3.")
        #expect(!desktop.talk.isRested())
        desktop.retype("")
        #expect(!desktop.awaitsApproval)
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed }.isEmpty)
        desktop.retype("3")
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Search: 3"])
    }

    enum EarlyStop: CaseIterable { case talk, cancel, bar }

    @Test(
        "A stop before the app names are ready starts nothing [control:desktop-talk-start]",
        arguments: EarlyStop.allCases
    )
    func stopWhileNamesLoad(_ stop: EarlyStop) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.approval = .destructive
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.catalog = {
            try? await Task.sleep(for: .milliseconds(200))
            return []
        }
        desktop.talk.isOn = stop == .talk
        desktop.words = "Preview"
        let start = Task {
            if stop == .bar {
                await desktop.find(on: mac, trusted: true)
            } else {
                await desktop.take(utterance: "Click Preview", on: mac)
            }
        }
        try await Task.sleep(for: .milliseconds(60))
        switch stop {
        case .talk: desktop.stopTalking()
        case .cancel: desktop.cancel()
        case .bar: desktop.reset()
        }
        await start.value
        #expect(windows.pressed.isEmpty && !desktop.isBusy, "\(desktop.phase)")
    }

    @Test("A turn is done only after its last step [control:desktop-talk-result]")
    func pendingResult() async throws {
        let fixture = ScreenFixture(id: 4, title: "Letter")
        let mac = try makeMac(windowServices: HostWindowServices(port: fixture.port, displays: fixture.areas))
        let window = try #require(fixture.port.windows(of: FakeJobWindows.processID).first)
        windows.state.withLock { $0.focused = window.element }
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await say("Tile this window left then click Preview", to: desktop, on: mac)
        guard case let .window(move, false) = desktop.phase else {
            Issue.record("Expected a window move, found \(desktop.phase)")
            return
        }
        await desktop.placeWindow(move, restore: false, on: mac)
        #expect(desktop.remaining.count == 1 && desktop.talk.conversation.turns.last?.result == nil)
        await say("stop", to: desktop, on: mac)
        #expect(desktop.talk.conversation.turns.last?.result == .stopped)
    }

    @Test("A step that is already set does not end the turn [control:desktop-talk-already]", arguments: [true, false])
    func alreadySetStep(stops: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Letter", [
            .box("Grid", 1).placed(x: 100, y: 100), .button("Preview").placed(x: 200, y: 100)
        ])])
        await say("Turn on Grid then click Preview", to: desktop, on: mac)
        #expect(desktop.phase == .ended(.alreadySet) && desktop.remaining.count == 1, "\(desktop.phase)")
        #expect(desktop.talk.conversation.turns.last?.result == nil)
        if stops {
            await say("stop", to: desktop, on: mac)
            #expect(desktop.talk.conversation.turns.last?.result == .stopped)
        } else {
            await desktop.next(on: mac)
            windows.edit("AXButton") { $0.title = "Archive" }
            await desktop.approve(on: mac)
            #expect(desktop.talk.conversation.turns.last?.result == .missed, "\(desktop.phase)")
        }
    }

    @Test("“Type Sam in it” uses the last field [control:desktop-talk-field]")
    func lastField() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await say("type Sam in it", to: desktop, on: mac)
        #expect(desktop.talk.notice == .question(.whichField), "\(desktop.phase)")
        await say("Type tea in search", to: desktop, on: mac)
        await desktop.approve(on: mac)
        await say("Type Sam in it.", to: desktop, on: mac)
        #expect(desktop.reviewedText == "Sam", "\(desktop.phase)")
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Search: tea", "Search: Sam"])
    }

    @Test("A quiet conversation forgets itself with the bar open [control:desktop-talk-quiet]")
    func quietConversation() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        #expect(desktop.talk.quietLimit == .seconds(300))
        desktop.talk.quietLimit = .milliseconds(150)
        await say("Click Preview", to: desktop, on: mac)
        #expect(desktop.talk.conversation.turns.count == 1)
        try await waitUntil { desktop.talk.conversation.turns.isEmpty }
        #expect(desktop.talk.conversation.subject == Conversation.Subject())
    }

    @Test("Only a native control ends the pause early [control:desktop-talk-pause]", arguments: [false, true])
    func pausePlace(inPage: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let link = FakePart(role: "AXLink", title: "Quiet Garden").placed(x: 100, y: 100)
        windows.show([.window("Letter", inPage ? [FakePart(role: "AXWebArea", parts: [link])] : [link])])
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        try #require(backend.latestSession).emit(.finalized("Quiet Garden"))
        try await waitUntil { desktop.talk.probe != nil }
        #expect(desktop.talk.probe?.isExact == !inPage)
    }

    @Test("A halt ends the whole request and proposes nothing else [control:desktop-talk-halt]", arguments: [
        "Stop the episode.", "stop", "halt everything", "Pause the video"
    ])
    func halt(_ words: String) async throws {
        let mac = try makeMac(model: FixedAnswer("Play (button)"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Letter", [
            .button("Play").placed(x: 100, y: 100), .button("Preview").placed(x: 200, y: 100)
        ])])
        await say("Preview then Play", to: desktop, on: mac)
        #expect(pressed("Preview", in: desktop) && desktop.remaining.count == 1)
        await say(words, to: desktop, on: mac)
        #expect(desktop.remaining.isEmpty && !desktop.awaitsApproval)
        #expect(windows.pressed.isEmpty)
        desktop.reset()
        await say("Stop the episode.", to: desktop, on: mac)
        #expect(!desktop.awaitsApproval && windows.pressed.isEmpty)
    }

    @Test("Text for an unknown field keeps the words and asks for the field")
    func unknownField() async throws {
        let model = FixedAnswer("Search (text field)")
        let mac = try makeMac(model: model)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await say("Type two litres in the amount", to: desktop, on: mac)
        guard case let .choose(fields, .exactName) = desktop.phase, let field = fields.first else {
            Issue.record("No choice, found \(desktop.phase)")
            return
        }
        #expect(fields.map(\.name) == ["Search"])
        desktop.choose(field, on: mac)
        #expect(desktop.phase == .text(field, .exactName))
        #expect(desktop.typed == "two litres")
        #expect(windows.state.withLock { $0.typed }.isEmpty)
    }

    @Test("A question of Vetro names what is missing and reads no window")
    func missingName() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await say("click it", to: desktop, on: mac)
        #expect(desktop.talk.notice == .question(.whichControl))
        #expect(desktop.talk.conversation.turns.last?.said == "click it")
        #expect(desktop.talk.conversation.turns.last?.result == .missed)
        #expect(!desktop.isBusy)
        #expect(windows.pressed.isEmpty)
    }

    enum Quiet: CaseIterable { case lock, password, turnedOff, close, hidden }

    @Test(
        "A lock, a password field or a closed bar forgets the conversation [control:desktop-talk-forget]",
        arguments: Quiet.allCases
    )
    func forgets(_ quiet: Quiet) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let backend = FakeDictationBackend()
        if quiet == .hidden { mac.ask.services.panel.show(mac) }
        await say("Click Preview", to: desktop, on: mac)
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        switch quiet {
        case .lock: power.setScreenLocked(true)
        case .password: power.setSecureEventInputEnabled(true)
        case .turnedOff: mac.turnAsk(false)
        case .close: mac.ask.services.closeDesktop()
        case .hidden: mac.ask.services.panel.close()
        }
        try await waitUntil { !desktop.talk.isOn && desktop.talk.conversation.turns.isEmpty }
        #expect(!desktop.talk.ear.isRecording)
        #expect(desktop.talk.conversation.subject == Conversation.Subject())
        #expect(windows.pressed.isEmpty)
    }

    @Test("A folded bar ends the microphone [control:desktop-talk-fold]")
    func foldedBar() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let panel = mac.ask.services.panel
        defer { mac.ask.services.closeDesktop() }
        panel.show(mac)
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        panel.fold()
        #expect(panel.bar.folded && !desktop.talk.isOn && !desktop.talk.ear.isRecording)
    }

    @Test("One conversation listens again after each step and ends at Stop [control:desktop-talk-loop]")
    func loop() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        #expect(desktop.stage == .listening)
        let first = try #require(backend.latestSession)
        first.emit(.volatile("Click"))
        try await waitUntil { desktop.talk.heard == "Click" }
        #expect(desktop.stage == .hearing)
        first.emit(.finalized("Click Preview"))
        try await waitUntil { pressed("Preview", in: desktop) }
        try await waitUntil { backend.latestSession !== first && desktop.talk.ear.phase == .listening }
        #expect(desktop.stage == .review)
        #expect(windows.pressed.isEmpty)
        await desktop.approve(on: mac)
        try await waitUntil { desktop.phase == .idle && desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.isOn)
        let last = try #require(backend.latestSession)
        last.emit(.finalized("Stop"))
        try await waitUntil { !desktop.talk.isOn }
        #expect(!desktop.talk.ear.isRecording)
    }

    @Test("Names in the window help speech only with the switch on [control:desktop-talk-names]", arguments: [
        false, true
    ])
    func namesForSpeech(isOn: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.hearNames = isOn
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        windows.show([.window("Letter", [
            .button("Kerning").placed(x: 100, y: 100), .button("Kerning").placed(x: 200, y: 100),
            .button("Step 2/3").placed(x: 300, y: 100),
            FakePart(role: "AXWebArea", parts: [FakePart(role: "AXLink", title: "Buy now").placed(x: 10, y: 70)])
        ])])
        let backend = FakeDictationBackend()
        var inputs: [MacAudioInput] = []
        desktop.beginTalk(on: mac) {
            inputs.append($0)
            return backend
        }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        let input = try #require(inputs.first)
        #expect(input.names == (isOn ? ["Kerning"] : []))
        #expect(input.hints.contains("Kerning") == isOn && !input.hints.contains("Buy now"))
        #expect(input.hints.contains("Vetro") && input.hints.contains("Letter"))
    }

    @Test("The words of a control end the pause early, and only the final words count [control:desktop-talk-early]")
    func earlyEnd() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Click Preview"))
        let start = ContinuousClock.now
        try await waitUntil { pressed("Preview", in: desktop) }
        #expect(start.duration(to: .now) < SpeechPause.open.duration)
        #expect(desktop.talk.probe?.isExact == true)
        #expect(windows.pressed.isEmpty)
    }

    @Test("A pause after “no” waits for the rest, and typing holds the microphone back")
    func patience() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        await say("Click Preview", to: desktop, on: mac)
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.volatile("No,"))
        try await waitUntil { desktop.talk.heard == "No," }
        try await Task.sleep(for: .milliseconds(700))
        #expect(pressed("Preview", in: desktop) && desktop.talk.heard == "No,")
        desktop.reset()
        try await waitUntil { desktop.talk.heard.isEmpty || desktop.talk.ear.phase == .idle }
        desktop.words = "a request by hand"
        try await waitUntil { !desktop.talk.ear.isRecording }
        #expect(desktop.words == "a request by hand" && desktop.talk.isOn)
    }

    @Test("A switch of the front app drops the words that were spoken for the old one")
    func changedApp() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await waitUntil { desktop.talk.ear.phase == .listening }
        let first = try #require(backend.latestSession)
        first.emit(.volatile("Click"))
        try await waitUntil { desktop.talk.heard == "Click" }
        front.front = try FrontApp(
            processID: 77,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.other"), name: "Other"),
            opensWebPages: false
        )
        try await waitUntil { backend.latestSession !== first && desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.heard.isEmpty && desktop.phase == .idle)
        #expect(windows.pressed.isEmpty)
    }
}
