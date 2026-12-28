import AskEngine
import AVFAudio
import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

struct WindowAnswerTests {
    private let controls = [
        ScreenControl(id: 0, name: "Alerts", kind: .onOffSwitch, isOn: true),
        ScreenControl(id: 1, name: "Sounds", kind: .onOffSwitch, isOn: false),
        ScreenControl(id: 2, name: "Preview", kind: .onOffSwitch),
        ScreenControl(id: 3, name: "Search", kind: .button),
        ScreenControl(id: 4, name: "Search", kind: .field),
        ScreenControl(id: 5, name: "Search Again", kind: .button)
    ]

    private func query(_ question: String, kind: AskTargetKind? = nil, partial: Bool = false) -> WindowAnswer {
        WindowAnswer(question, controls: controls, kind: kind, partial: partial)
    }

    @Test("A switch state comes from what was read, including unknown states")
    func states() {
        let on = query("Which switches are on?")
        #expect(on.evidence.map(\.id) == [0])
        #expect(on.unknownStates == 1)
        #expect(on.summary == "Alerts was on.")
        #expect(query("Which switches are off?").summary == "Sounds was off.")
        #expect(query("Which switches are off?").evidence.map(\.id) == [1])
        #expect(query("Is Sounds on?").summary == "Sounds was off.")
        #expect(query("Is Preview off?").summary?.contains("couldn’t read") == true)
    }

    @Test("A question uses all exact matches and counts partial results conservatively")
    func names() {
        #expect(query("Where is Search?").evidence.map(\.id) == [3, 4])
        #expect(query("Where is “Search”?", kind: .field).evidence.map(\.id) == [4])
        #expect(query("How many buttons?", partial: true).summary?.hasPrefix("At least 2 ") == true)
        #expect(query("How many text fields?").evidence.map(\.id) == [4])
        #expect(query("Search").evidence.map(\.id) == [3, 4, 5])
        #expect(query("Where is Send?", partial: true).summary?.contains("last check") == true)
        #expect(query("Click Search then type").evidence.isEmpty)
    }

    @Test("A location question can distinguish same-named fields and buttons without using them")
    func findByRole() {
        #expect(query("Where is the Search button?").evidence.map(\.id) == [3])
        #expect(query("Find the Search field").evidence.map(\.id) == [4])
        #expect(query("Show me the “Search” text field").evidence.map(\.id) == [4])
        #expect(query("Locate the Alerts switch").evidence.map(\.id) == [0])
        #expect(query("Where is the Search tab?").evidence.isEmpty)
        #expect(query("Find Search").evidence.map(\.id) == [3, 4])
        #expect(query("Find Search", kind: .field).evidence.map(\.id) == [4])
        #expect(query("Find the Search button", kind: .field).evidence.isEmpty)
        #expect(query("Where is “Search button”?").evidence.isEmpty)
        for command in ["Find", "Find Next", "Find Previous", "Find in Page", "Find and Replace"] {
            #expect(!WindowAnswer.recognizes(command))
        }
    }
}

extension WindowAnswerTests {
    @Test("The location and map use the target display, including displays left of or above the main one")
    func relativePosition() throws {
        let screens = [
            CGRect(x: 0, y: 0, width: 1920, height: 1080),
            CGRect(x: -1000, y: 0, width: 1000, height: 800),
            CGRect(x: 0, y: 1080, width: 800, height: 600)
        ]
        let left = try #require(ControlPlace(target: CGRect(x: -100, y: 340, width: 20, height: 20), screens: screens))
        #expect(left.label == "Top right · Display 2")
        let above = try #require(ControlPlace(target: CGRect(x: 380, y: -60, width: 40, height: 20), screens: screens))
        #expect(above.label == "Bottom · Display 3")
        #expect(ControlPlace(target: CGRect(x: 0, y: -800, width: 20, height: 20), screens: screens) == nil)
        let found = WindowAnswer("Where is Search?", controls: controls, kind: .field, partial: false) { _ in
            above.description
        }
        #expect(found.summary == "Found Search at the bottom of display 3.")
    }
}

extension DesktopAskTests {
    @Test("Automatic voices keep a chosen region for short answers and respect an explicit voice")
    func replyLanguages() throws {
        let preferred = Locale(identifier: "fr-FR")
        let french = DesktopVoiceSample.message(for: preferred)
        let german = DesktopVoiceSample.message(for: Locale(identifier: "de-DE"))
        #expect(MacAnswerSpeech.language(for: "6", preferred: preferred) == "fr-FR")
        #expect(MacAnswerSpeech.language(for: french, preferred: preferred) == "fr-FR")
        #expect(MacAnswerSpeech.language(for: german, preferred: preferred) == "de")
        let options = DesktopPreferences(nil)
        options.language = "fr-FR"
        let automatic = try #require(options.synthesizer() as? MacAnswerSpeech)
        if let voice = AVSpeechSynthesisVoice(language: "fr-FR") {
            #expect(automatic.selectedVoice(for: "6")?.identifier == voice.identifier)
            options.voice = voice.identifier
            let fixed = try #require(options.synthesizer() as? MacAnswerSpeech)
            #expect(fixed.selectedVoice(for: german)?.identifier == voice.identifier)
        }
        let missing = MacAnswerSpeech(voice: "org.example.missing", locale: preferred)
        #expect(missing.selectedVoice(for: german)?.identifier == automatic.selectedVoice(for: german)?.identifier)
    }

    @Test("A calendar view request stays in the active app and needs approval")
    func calendarView() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        windows.show([.window("Diary", [
            .button("Month").placed(x: 100, y: 180),
            FakePart.box("Show Weekends", 0).placed(x: 100, y: 240)
        ])])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Switch to the monthly view"
        await desktop.find(on: mac)
        guard case let .show(item, _) = desktop.phase else {
            Issue.record("Expected a highlight for a calendar button, got \(desktop.phase)")
            return
        }
        #expect(item.name == "Month" && windows.pressed.isEmpty)
    }

    @Test("A request to find a control gives guidance with no input")
    func findControlInPlan() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Find the Preview button"
        await desktop.find(on: mac)
        guard case let .choose(choices, _) = desktop.phase else {
            Issue.record("A lookup should open Explore")
            return
        }
        let answer = WindowAnswer(desktop.words, controls: choices, kind: nil, partial: false)
        #expect(answer.evidence.map(\.name) == ["Preview"])
        try desktop.choose(#require(answer.evidence.first), on: mac)
        await desktop.approve(on: mac)
        #expect(desktop.currentMode == .explore && windows.pressed.isEmpty)
    }

    @MainActor
    private final class TestSpeech: AnswerSpeech {
        var lines: [String] = []
        var isSpeaking = false

        func read(_ answer: String) {
            lines.append(answer)
            isSpeaking = true
        }

        func stop() { isSpeaking = false }
    }

    @Test("By default only an explicit read speaks an answer. Editing, pausing and turning off Ask stop speech")
    func readAloud() async throws {
        let mac = try makeMac()
        let voice = TestSpeech()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.mode = .explore
        desktop.words = "How many buttons?"
        await desktop.find(on: mac)
        guard case let .choose(controls, _) = desktop.phase else {
            Issue.record("Expected a control list")
            return
        }
        let answer = WindowAnswer(desktop.words, controls: controls, kind: nil, partial: false)
        #expect(voice.lines.isEmpty)
        desktop.readAnswer(answer, on: mac, using: voice)
        desktop.readAnswer(answer, on: mac, using: voice)
        #expect(voice.lines == ["2 matching controls at the last check."])
        desktop.words = "How many fields?"
        #expect(!voice.isSpeaking)
        let next = WindowAnswer(desktop.words, controls: controls, kind: nil, partial: false)
        desktop.readAnswer(next, on: mac, using: voice)
        #expect(voice.isSpeaking)
        desktop.pause(on: mac)
        #expect(!voice.isSpeaking)
        desktop.readAnswer(next, on: mac, using: voice)
        #expect(!voice.isSpeaking)
        await desktop.resume(on: mac)
        desktop.readAnswer(next, on: mac, using: voice)
        #expect(voice.isSpeaking)
        mac.turnAsk(false)
        #expect(!voice.isSpeaking)
        #expect(desktop.words.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("Automatic replies are opt-in and cannot compete with voice commands, a local tool or a lock")
    func spokenReplies() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        let desktop = mac.ask.services.desktop
        let voice = TestSpeech()
        options.makeVoice = { _, _, _ in voice }
        defer { desktop.reset() }
        desktop.words = "How many buttons?"
        await desktop.find(on: mac)
        #expect(voice.lines.isEmpty && !options.speakReplies)
        options.speakReplies = true
        await desktop.refreshControls(on: mac)
        #expect(voice.lines == ["2 matching controls at the last check."])
        desktop.stopSpeaking()
        desktop.listenForCommands(on: mac, using: FakeDictationBackend())
        try await waitUntil { desktop.commands.phase == .listening }
        await desktop.refreshControls(on: mac)
        #expect(!voice.isSpeaking && voice.lines.count == 1)
        desktop.commands.clear()
        mac.ask.services.link.pending = desktop.request
        await desktop.refreshControls(on: mac)
        mac.ask.services.link.pending = nil
        #expect(!voice.isSpeaking && voice.lines.count == 1)
        await desktop.refreshControls(on: mac)
        #expect(voice.isSpeaking && voice.lines.count == 2)
        power.setScreenLocked(true)
        try await waitUntil { !voice.isSpeaking }
        #expect(!desktop.isBusy && windows.pressed.isEmpty)
    }

    @Test("Spoken replies wait for permission and read only the requested total or a single answer")
    func spokenEvidence() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let voice = TestSpeech()
        mac.ask.services.preferences.makeVoice = { _, _, _ in voice }
        mac.ask.services.preferences.speakReplies = true
        defer { desktop.reset() }
        windows.show([FakePart(
            role: "AXWindow",
            title: "Expenses",
            frame: .init(x: 0, y: 0, width: 500, height: 300),
            parts: [.text("Train £5").placed(x: 10, y: 40), .text("Flight £90").placed(x: 10, y: 80)]
        )])
        desktop.words = "Total train"
        await desktop.find(on: mac)
        #expect(voice.lines.isEmpty && desktop.phase == .readConsent)
        await desktop.inspect(on: mac, image: false)
        #expect(voice.lines == ["£5.00 across 1 visible row"])
        desktop.words = "Flight"
        #expect(!voice.isSpeaking && voice.lines.count == 1)
        desktop.reset()
        desktop.words = "Read this window"
        await desktop.find(on: mac)
        await desktop.inspect(on: mac, image: false)
        #expect(voice.lines.last == "2 visible rows")
        #expect(windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("The app can explain a named or pointed control without approving it", arguments: [true, false])
    func controlHelp(pointed: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        mac.ask.services.preferences.advanced = true
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        windows.show([.window("Draft Letter", [.button("Preview").placed(x: 100, y: 100)])])
        windows.state.withLock { $0.help = "See the layout before printing." }
        ask.pointingAt = pointed ? CGPoint(x: 101, y: 101) : nil
        ask.words = pointed ? "What does this do?" : "What does the Preview button do?"
        await ask.find(on: mac)
        guard case let .show(item, .exactName) = ask.phase else {
            Issue.record("Expected an explanation, got \(ask.phase)")
            return
        }
        #expect(ask.request?.look?.windowTitle == "Draft Letter")
        #expect(ask.request?.help == "See the layout before printing.")
        #expect(!ask.canOfferPress(item, on: mac))
        if pointed {
            try requestImage(mac, name: "explain", height: 385, expected: [
                "Draft Letter", "Preview", "See the layout before printing.", "Read Aloud"
            ])
        }
        let voice = TestSpeech()
        ask.speakHelp(on: mac, using: voice)
        #expect(voice.lines == ["Preview. See the layout before printing."])
        ask.reset()
        #expect(!voice.isSpeaking && ask.request == nil && windows.pressed.isEmpty)
    }

    @Test("Help skips fields and ordinary action reviews")
    func fieldHelp() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        windows.state.withLock { $0.help = "Example" }
        for phrase in ["What does Search do?", "Preview"] {
            ask.words = phrase
            await ask.find(on: mac)
            #expect(ask.request?.help == nil)
            ask.reset()
        }
        #expect(windows.state.withLock { $0.helpReads } == 0)
        let target = try #require(front.front)
        let reading = await mac.accessibilityReader.readScreen(target)
        guard case let .read(look) = reading else { Issue.record("Missing screen summary")
            return
        }
        #expect(look.windowTitle == nil)
    }
}
