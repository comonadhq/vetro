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
    }

    @Test(
        "The card names the step, the exact text and the button [control:desktop-voice-states]",
        .enabled(if: FullRun.isOn),
        arguments: [
            (.review, ["Press Preview", "You said “Click Preview”", "Do It", "Change", "stops everything"]),
            (.saidYes, ["Press Preview", "Almost. Vetro needs your hand for this", "Do It"]),
            (.steps, ["Press Preview", "Then: Next Page", "Do It"]),
            (.text, ["Add this text to Quantity", "free", "Vetro adds exactly this text", "Do It"]),
            (.app, ["Switch to Notes", "Do It"])
        ] as [(State, [String])]
    )
    func card(of state: State, words: [String]) async throws {
        try await show(state) { view in
            let (window, content) = host(view)
            defer { window.close() }
            window.appearance = NSAppearance(named: .aqua)
            let text = try await waitForVisibleText(words, in: content, timeout: .seconds(4))
            #expect(text.showsAll, "\(text)")
        }
    }

    @Test(
        "A picture of each state",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] != nil),
        arguments: State.allCases
    )
    func picture(of state: State) async throws {
        try await show(state) { try await save($0, named: state.rawValue) }
    }

    private func show(_ state: State, _ look: (DesktopAskView) async throws -> Void) async throws {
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
        try await look(DesktopAskView(mac: mac, desktop: desktop))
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
            let sample = DictationMicrophone(id: "sample", name: "Sample Microphone", device: 0)
            desktop.talk.notice = .fault(.lost(phone, instead: sample))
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

    private func host(_ view: some View) -> (window: NSWindow, content: NSView) {
        let area = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = DesktopBar.Layout.card.frame(in: area, near: nil, height: 620).size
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
        hosted.layoutSubtreeIfNeeded()
        return (window, hosted)
    }

    private func save(_ view: some View, named name: String) async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"])
        let (window, hosted) = host(view)
        for (style, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            window.appearance = NSAppearance(named: appearance)
            hosted.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(450))
            hosted.layoutSubtreeIfNeeded()
            let bitmap = try #require(hosted.bitmapImageRepForCachingDisplay(in: hosted.bounds))
            window.appearance?.performAsCurrentDrawingAppearance { hosted.cacheDisplay(in: hosted.bounds, to: bitmap) }
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(filePath: folder).appending(path: "voice-\(name)-\(style).png"))
        }
    }
}
