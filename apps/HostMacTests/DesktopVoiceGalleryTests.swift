import AppKit
import AVFAudio
import Commander
import CoreProtocol
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Each state of voice on the Mac has its words and one card", .serialized, .timeLimit(.minutes(5)))
struct DesktopVoiceGalleryTests {
    private let suite = DesktopAskTests()
    private let backend = FakeDictationBackend()
    private let question = MicrophoneQuestion()

    enum State: String, CaseIterable {
        case turnOn = "turn-on"
        case file = "speech-file"
        case ready = "speech-ready"
        case refused, noMicrophone = "no-microphone", lost = "lost-microphone"
        case terminal, viewOnly = "view-only"
        case asking, listening, german, hearing
        case review, saidYes = "said-yes", steps, text, app
        case done, quiet, halted, choose, looking

        var words: [String] {
            switch self {
            case .turnOn: ["Talk to your Mac", "What Vetro reads", "Not Now", "Turn On and Talk"]
            case .file: ["speech from Apple", "40%", "Cancel"]
            case .ready: ["Ready.", "Talk"]
            case .refused: ["Turn on Vetro for Mac in Privacy & Security, Microphone", "Open Settings"]
            case .noMicrophone: ["This Mac has no microphone. Your iPhone can be one", "Try Again"]
            case .lost: ["Your iPhone is not here now", "Use Sample Microphone", "Try Again"]
            case .terminal: ["Vetro does not work in Terminal"]
            case .viewOnly: ["View-Only is on", "Change"]
            case .asking: ["macOS asks for the microphone. Click Allow"]
            case .listening: ["Listening", "Open Notes", "Some code editors", "stops everything"]
            case .german: ["Vetro listens in German", "Switch to English", "Klicke auf Suchen"]
            case .hearing: ["put it on the"]
            case .review: ["Press Preview", "You said “Click Preview”", "Do It", "Change", "stops everything"]
            case .saidYes: ["Press Preview", "Almost. Vetro needs your hand for this", "Do It"]
            case .steps: ["Press Preview", "Then: Next Page", "Do It"]
            case .text: ["Add this text to Quantity", "free", "Vetro adds exactly this text", "Do It"]
            case .app: ["Switch to Notes", "Do It"]
            case .done: ["Turn Grid on", "Done", "Undo", "Put it on the left"]
            case .quiet: ["Vetro stopped listening after 45 quiet seconds", "Talk Again"]
            case .halted: ["Stopped. Nothing more will run", "Talk Again"]
            case .choose: ["You said “Next Page”"]
            case .looking: ["You said “Click Preview”", "Reading this window"]
            }
        }
    }

    @Test("The words of each state [control:desktop-voice-states]", arguments: State.allCases)
    func state(_ state: State) async throws {
        suite.windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100),
            .box("Grid", 0).placed(x: 300, y: 100),
            FakePart(role: "AXTextField", title: "Quantity", frame: CGRect(x: 100, y: 240, width: 90, height: 20))
        ])])
        let mac = try suite.makeMac(applications: suite.withNotes)
        mac.ask.services.preferences.language = "en-GB"
        mac.ask.services.preferences.speech.openInput = { [backend] _ in backend }
        if state != .turnOn { mac.turnAsk(true) }
        let desktop = mac.ask.services.desktop
        desktop.talk.use(AppNames(["Notes", "Calendar"]))
        defer {
            desktop.endTalk()
            desktop.reset()
            question.allow()
        }
        try await prepare(state, mac, desktop)
        let view = DesktopAskView(mac: mac, desktop: desktop)
        let text = try await read(view, named: state.rawValue, expecting: state.words)
        #expect(text.showsAll, "\(text)")
        if state == .review {
            for repeated in ["Press this control", "Ready for review", "Exact names only", "Top left"] {
                #expect(text.lacks(repeated), "\(repeated)")
            }
        }
    }

    private func talk(_ mac: HostSessionController, _ desktop: DesktopAsk) async throws {
        desktop.beginTalk(on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
    }

    private func prepare(_ state: State, _ mac: HostSessionController, _ desktop: DesktopAsk) async throws {
        let options = mac.ask.services.preferences
        switch state {
        case .turnOn: break
        case .file, .ready:
            options.speech.language.availability = { _ in state == .file ? .missing("en-GB") : .ready("en-GB") }
            options.speech.language.backend = backend
            await options.speech.language.check(options.locale)
            desktop.talk.notice = .fault(.speechFile("en-GB"))
            guard state == .file else { return }
            options.speech.language.download()
            try await suite.waitUntil { backend.assets.state.withLock { $0.progress != nil } }
            let progress = backend.assets.state.withLock(\.progress)
            progress?(40)
        case .refused: desktop.talk.notice = .fault(.refused)
        case .noMicrophone: desktop.talk.notice = .fault(.noMicrophone)
        case .lost:
            let phone = MicrophoneChoices.Missing(id: "phone", name: "Kitchen iPhone", isPhone: true)
            desktop.talk.notice = .fault(.lost(phone, instead: "Sample Microphone"))
        case .terminal:
            suite.front.front = try FrontApp(
                processID: 77,
                app: MenuApp(bundleID: FrontmostAppBundleID("com.apple.Terminal"), name: "Terminal"),
                opensWebPages: false
            )
            desktop.talk.notice = .blocked(.protected("Terminal"))
        case .viewOnly:
            mac.isViewOnly = true
            desktop.talk.notice = .blocked(.viewOnly)
        case .quiet: desktop.talk.notice = .ended(.quiet)
        case .halted: desktop.talk.notice = .ended(.halted)
        case .looking:
            desktop.talk.conversation.hear("Click Preview", as: nil, in: "Letter", at: .now)
            desktop.applySpokenOrigin(verified: false)
            desktop.phase = .looking
        default: try await prepareTalk(state, mac, desktop)
        }
    }

    private func prepareTalk(_ state: State, _ mac: HostSessionController, _ desktop: DesktopAsk) async throws {
        let options = mac.ask.services.preferences
        switch state {
        case .asking:
            options.speech.openInput = { [question] _ in question }
            options.microphones.access = { .notAsked }
            desktop.beginTalk(on: mac)
            try await suite.waitUntil { desktop.stage == .asking }
        case .listening: try await talk(mac, desktop)
        case .german:
            options.language = "de-DE"
            try await talk(mac, desktop)
        case .hearing:
            try await talk(mac, desktop)
            try #require(backend.latestSession).emit(.volatile("Open Notes and put it on the"))
            try await suite.waitUntil { !desktop.talk.heard.isEmpty }
        case .done:
            try await talk(mac, desktop)
            suite.windows.state.withLock { state in
                state.afterPress = { [windows = suite.windows] in windows.edit("AXCheckBox") { $0.number = 1 } }
            }
            defer { suite.windows.state.withLock { $0.afterPress = nil } }
            await desktop.take(utterance: "Turn on Grid", on: mac)
            await desktop.approveShown(on: mac)
            try await suite.waitUntil { desktop.phase == .idle }
        default:
            try await talk(mac, desktop)
            await say(state, mac, desktop)
        }
    }

    private func say(_ state: State, _ mac: HostSessionController, _ desktop: DesktopAsk) async {
        switch state {
        case .steps: await desktop.take(utterance: "Preview then Next Page", on: mac)
        case .text: await desktop.take(utterance: "Fill the quantity field with free", on: mac)
        case .app: await desktop.take(utterance: "Open Notes", on: mac)
        case .choose:
            suite.windows.show([.window("Letter", [
                .button("Next Page").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100)
            ])])
            await desktop.take(utterance: "Next Page", on: mac)
        case .saidYes:
            await desktop.take(utterance: "Click Preview", on: mac)
            await desktop.take(utterance: "yes", on: mac)
        default: await desktop.take(utterance: "Click Preview", on: mac)
        }
        desktop.talk.changedAt = .now - .seconds(2)
    }

    private func read(
        _ view: some View, named name: String, size: CGSize? = nil, expecting words: [String]
    ) async throws -> VisibleText {
        let area = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = size ?? DesktopBar.Layout.card.frame(in: area, near: nil, height: 620).size
        let still = VetroOpticalPolicy(reduceMotion: true)
        let hosted = NSHostingView(
            rootView: view.environment(\.vetroOptics, still)
                .background(Color(nsColor: .windowBackgroundColor))
        )
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosted
        for (style, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            window.appearance = NSAppearance(named: appearance)
            hosted.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(450))
            hosted.layoutSubtreeIfNeeded()
            guard let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { continue }
            let bitmap = try #require(hosted.bitmapImageRepForCachingDisplay(in: hosted.bounds))
            window.appearance?.performAsCurrentDrawingAppearance { hosted.cacheDisplay(in: hosted.bounds, to: bitmap) }
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(filePath: folder).appending(path: "voice-\(name)-\(style).png"))
        }
        return try await waitForVisibleText(words, in: hosted)
    }

    @Test("The voice page starts with four choices, and Advanced holds each other one [control:desktop-voice-choices]")
    func voicePage() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        await options.speech.language.check(options.locale)
        let advanced = [
            "Speech engine", "Whisper Base", "Listen", "Preview requests after dictation",
            "Use names in the front window", "Reduce echo with voice processing", "Voice of the answers", "Speed",
            "Speech corrections", "Speaker verification", "Phrase calibration"
        ]
        for isOpen in [false, true] {
            let size = CGSize(width: 535, height: isOpen ? 1180 : 760)
            let page = Form { DesktopVoiceRows(mac: mac, options: options, showsAdvanced: isOpen) }.formStyle(.grouped)
            let words = ["Microphone", "Language", "Key", "Speak answers", "Lock your iPhone", "Advanced"]
            let text = try await read(
                page,
                named: isOpen ? "page-advanced" : "page",
                size: size,
                expecting: words + (isOpen ? advanced : [])
            )
            #expect(text.showsAll, "\(text)")
            guard !isOpen else { continue }
            for hidden in ["Whisper Base", "Preview requests", "Reduce echo", "Phrase calibration"] {
                #expect(text.lacks(hidden), "\(hidden)")
            }
        }
        #expect(!mac.ask.services.isListening)
    }

    @Test("The setup of Ask shows its three rows")
    func setupPage() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        await mac.recheckPermissions()
        let options = mac.ask.services.preferences
        await options.speech.language.check(options.locale)
        let text = try await read(
            AskSetupGuide(mac: mac),
            named: "setup",
            size: CGSize(width: 560, height: 380),
            expecting: ["Ask is on", "Accessibility", "is ready", "Space", "Talk to Vetro"]
        )
        #expect(text.showsAll, "\(text)")
    }
}
