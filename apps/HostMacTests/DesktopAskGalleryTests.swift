import AppKit
import AVFAudio
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("A silent input explains how to recover and live words stay on the listening card")
    func listeningCard() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let input = MacAudioInput(uid: "", echo: false)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let audio = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000))
        let samples = try #require(audio.floatChannelData?[0])
        audio.frameLength = audio.frameCapacity
        samples.update(repeating: 0, count: Int(audio.frameLength))
        ask.audioInput = input
        let backend = FakeDictationBackend()
        ask.dictate(on: mac, using: backend)
        try await waitUntil { ask.draft.phase == .listening }
        #expect(ask.voiceEdge(hoveringApproval: false) == .listening)
        input.prepareForSpeech(audio)
        try requestImage(mac, name: "mic-silent", height: 307, expected: [
            "No microphone signal", input.name, "Stop Dictation"
        ])
        samples[50] = 0.3
        input.prepareForSpeech(audio)
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Open Calendar"))
        session.emit(.volatile("and show next month"))
        try await waitUntil { ask.draft.partial == "and show next month" }
        try requestImage(mac, name: "listening", height: 307, expected: [
            "Open Calendar", "and show next month", "Listening", "Stop Dictation"
        ])
        await ask.draft.stop()
        try await waitUntil { !ask.draft.isRecording }
        #expect(ask.voiceEdge(hoveringApproval: true) == .unlit)
        #expect(ask.words == "Open Calendar" && windows.pressed.isEmpty)
    }

    enum Sample: String, CaseIterable {
        case explore, review, pause, answer

        var expected: [String] {
            switch self {
            case .explore: ["Stop", "3 controls", "Letter", "Refresh"]
            case .answer: ["Stop", "Found Preview", "Preview", "Refresh"]
            case .review: ["Stop", "Do It", "Step 1 of 2", "Then: Search"]
            case .pause: ["Stop", "Resume", "Paused"]
            }
        }
    }

    @Test("A desktop request keeps Stop visible above results and approval", arguments: Sample.allCases)
    func visibleActions(sample: Sample) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.mode = sample == .explore || sample == .answer ? .explore : .review
        desktop.words = switch sample {
        case .explore: ""
        case .answer: "Where is Preview?"
        case .review, .pause: "Preview then Search"
        }
        await desktop.find(on: mac)
        if sample == .pause { desktop.pause(on: mac) }
        let panel = DesktopAskView(mac: mac, desktop: desktop).frame(width: 436, height: 432)
        let size = CGSize(width: 436, height: 432)
        let text = try visibleText(of: panel, size: size, expecting: sample.expected)
        #expect(text.showsAll, "\(text)")
        guard let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let output = URL(filePath: folder, directoryHint: .isDirectory)
        for (style, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let data = try hostPNG(of: panel, in: appearance)
            try data.write(to: output.appending(path: "mac-\(sample.rawValue)-\(style).png"))
        }
    }
}

extension DesktopAskTests {
    @Test("The Mac shows each proposed filename before a move and offers Undo afterward")
    func filingPanel() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let root = URL(filePath: "/private/tmp", directoryHint: .isDirectory)
            .appending(path: "Vetro Preview \(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            desktop.reset()
            try? FileManager.default.removeItem(at: root)
        }
        let names = ["Q3 Receipt 1.pdf", "Q3 Receipt 2.pdf", "Train receipt Q3.pdf", "Hotel receipt Q3.pdf"]
        for name in names {
            try Data(name.utf8).write(to: root.appending(path: name))
        }
        desktop.words = "Move Q3 receipts into a folder called Finance"
        await desktop.find(on: mac)
        let job = try #require(desktop.filing)
        try requestImage(mac, name: "source", height: 326, expected: ["Search Desktop", "Choose Folder", "Stop"])
        await job.inspect(root, on: mac)
        try requestImage(mac, name: "files", height: 502, expected: names + ["Create & Move 4", "Stop"])
        await job.approve(on: mac)
        try requestImage(mac, name: "done", height: 382, expected: ["Moved 4 of 4 files", "Undo", "Done"])
        await job.undo(on: mac)
        try requestImage(mac, name: "undo", height: 293, expected: ["Undone", "Done"])
        desktop.reset()
        try FileManager.default.createDirectory(
            at: root.appending(path: "Estimates"),
            withIntermediateDirectories: false
        )
        desktop.words = "Rename folder Estimates to Quotes"
        await desktop.find(on: mac)
        let rename = try #require(desktop.filing)
        await rename.inspect(root, on: mac)
        try requestImage(mac, name: "rename", height: 374, expected: ["Estimates", "Quotes", "Rename Folder", "Stop"])
        desktop.reset()
        desktop.words = "Move Q3 receipts into a folder called Finance then open Calculator"
        await desktop.find(on: mac)
        let move = try #require(desktop.filing)
        await move.inspect(root, on: mac)
        await move.approve(on: mac)
        try requestImage(mac, name: "file-next", height: 418, expected: ["Calculator", "Continue", "Undo", "Stop"])
        await move.undo(on: mac)
        #expect(desktop.remaining.isEmpty)
    }

    func requestImage(
        _ mac: HostSessionController,
        name: String,
        height: CGFloat,
        expected: [String]
    ) throws {
        let area = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = DesktopBar.Layout.card.frame(in: area, near: nil, height: height).size
        let view = DesktopAskView(mac: mac, desktop: mac.ask.services.desktop)
            .frame(width: size.width, height: size.height)
        let text = try visibleText(of: view, expecting: expected)
        #expect(text.showsAll, "\(text)")
        guard let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let root = URL(filePath: folder, directoryHint: .isDirectory)
        for (style, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let data = try hostPNG(of: view, in: appearance)
            try data.write(to: root.appending(path: "mac-\(name)-\(style).png"))
        }
    }
}

extension DesktopAskTests {
    @Test("A missing suggestion can be found without rewriting the plan")
    func missingSuggestion() async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.ask.services.assistant.select(.builtIn)
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "See the draft then Search"
        await ask.find(on: mac)
        guard case let .choose(suggestions, .model) = ask.phase else {
            Issue.record("Expected suggestions, saw \(ask.phase)")
            return
        }
        #expect(suggestions.map(\.name) == ["Search"])
        try requestImage(mac, name: "suggestions", height: 403, expected: [
            "See the draft", "Search", "Other Controls", "Edit Request", "Step 1 of 2", "Stop"
        ])
        await ask.browseControls(on: mac)
        guard case let .choose(controls, .exactName) = ask.phase else {
            Issue.record("Missing controls")
            return
        }
        try requestImage(mac, name: "choose", height: 532, expected: [
            "See the draft", "3 of 3", "Preview", "Send", "Search", "Edit Request", "Stop"
        ])
        let matches = DesktopAsk.matchingControls(controls, filter: "  réVI  ")
        #expect(matches.map(\.name) == ["Preview"])
        #expect(DesktopAsk.matchingControls(controls, filter: "other").isEmpty)
        #expect(DesktopAsk.matchingControls(controls, filter: "") == controls)
        let preview = try #require(matches.first)
        await ask.approve(on: mac)
        ask.choose(preview, on: mac)
        #expect(ask.phase == .review(preview, .press, .exactName))
        #expect(ask.words == "See the draft")
        #expect(ask.remaining.map(\.value) == ["Search"])
        #expect(windows.pressed.isEmpty)
        await ask.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
        await ask.next(on: mac)
        guard case let .text(field, _) = ask.phase else {
            Issue.record("Lost the next step")
            return
        }
        #expect(field.name == "Search")
    }

    @Test("A request for a summary asks before reading text or an image")
    func summaryConsent() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Summarize this window"
        await ask.find(on: mac)
        #expect(ask.phase == .readConsent)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        let expected = ["Explain Text Once", "Read Visible Text", "Explain Scanned Text", "Stop"] +
            (DesktopExplanation.hasVision ? ["Explain Image"] : [])
        try requestImage(mac, name: "explain-consent", height: 552, expected: expected)
    }

    @Test("Searching from a suggestion checks that the same document is still in front", arguments: 0 ... 3)
    func changedSuggestions(_ change: Int) async throws {
        let mac = try makeMac(model: FixedAnswer("Preview (button)"))
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "See the draft then Search"
        await ask.find(on: mac)
        #expect(ask.canBrowseControls)
        switch change {
        case 0: windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        case 1: windows.edit("AXWindow") { $0.title = "Other letter" }
        case 2: windows.open(.window("Question", isModal: true, [.button("Preview").placed(x: 100, y: 100)]))
        default: ask.cancel()
        }
        await ask.browseControls(on: mac)
        #expect(!ask.isBusy && ask.remaining.isEmpty)
        #expect(windows.pressed.isEmpty)
    }

    @Test("Searching other controls keeps guidance and guarded actions read only", arguments: [true, false])
    func guardedChoices(_ guided: Bool) async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.turnAsk(true)
        mac.ask.services.preferences.advanced = true
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = guided ? .show : .review
        ask.words = "See the draft"
        await ask.find(on: mac)
        await ask.browseControls(on: mac)
        guard case let .choose(controls, .exactName) = ask.phase else {
            Issue.record("No alternatives")
            return
        }
        let item = try #require(controls.first { $0.name == (guided ? "Preview" : "Send") })
        ask.choose(item, on: mac)
        #expect(ask.phase == .show(item, .exactName))
        #expect(!ask.canOfferPress(item, on: mac))
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
    }

    @Test("Searching for a draft destination only offers fields from the fresh reading")
    func otherFields() async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Please type “Meeting at noon” for me"
        await ask.find(on: mac)
        #expect(ask.canBrowseControls)
        windows.changeFirst([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100),
            FakePart(role: "AXTextField", title: "Notes").placed(x: 100, y: 200)
        ])])
        await ask.browseControls(on: mac)
        guard case let .choose(controls, .exactName) = ask.phase else {
            Issue.record("No draft destinations")
            return
        }
        #expect(controls.map(\.name) == ["Notes"])
        let field = try #require(controls.first)
        ask.choose(field, on: mac)
        #expect(ask.phase == .review(field, .type("Meeting at noon"), .exactName))
        #expect(windows.state.withLock { $0.typed.isEmpty })
        windows.edit("AXWindow") { $0.title = "Changed" }
        await ask.approve(on: mac)
        #expect(windows.state.withLock { $0.typed.isEmpty })
    }

    @Test("Editing a suggested action keeps later steps", arguments: [true, false])
    func editChoice(_ search: Bool) async throws {
        let mac = try makeMac(model: FixedAnswer("Preview (button)"))
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "See the draft then Search"
        await ask.find(on: mac)
        if search { await ask.browseControls(on: mac) }
        ask.revise(on: mac)
        #expect(ask.phase == .idle)
        #expect(try ask.preview.get().steps.map(\.value) == ["See the draft", "Search"])
        #expect(windows.pressed.isEmpty)
    }

    @Test("App opening shows the app and the next step before approval")
    func openPreview() async throws {
        let apps = DesktopApplications(
            running: { [] },
            activate: { _, _ in false },
            isFrontmost: { _ in true },
            opening: AppOpening(
                lookup: InstalledMacApp.lookup,
                unchanged: { _ in false },
                open: { _, _ in Issue.record("Approval preview launched a real app") }
            )
        )
        let mac = try makeMac(applications: apps)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Open Calculator then menu Basic"
        await desktop.find(on: mac)
        try requestImage(
            mac,
            name: "app",
            height: 380,
            expected: ["Open Calculator", "Do It", "Then", "Basic", "Stop"]
        )
    }

    @Test("The entry bar keeps an editable draft and its app together before the request")
    func entryBar() throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Move Q3 receipts into a folder called Finance"
        let area = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = DesktopBar.Layout.entry.frame(in: area, near: nil).size
        let bar = EntryFixture(mac: mac).padding(2).frame(width: size.width, height: size.height)
        let text = try visibleText(of: bar, expecting: ["receipts", "Finance", "Finder"])
        #expect(text.showsAll, "\(text)")
        #expect(desktop.phase == .idle)
        guard let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let root = URL(filePath: folder, directoryHint: .isDirectory)
        let folded = DesktopMark(side: 48, open: 0).frame(width: 52, height: 52)
        for (style, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            try hostPNG(of: folded, in: appearance).write(to: root.appending(path: "mac-folded-\(style).png"))
            try hostPNG(of: bar, in: appearance).write(to: root.appending(path: "mac-entry-\(style).png"))
        }
    }
}

private struct EntryFixture: View {
    let mac: HostSessionController
    @FocusState private var editing: Bool

    var body: some View {
        DesktopCommandBar(
            mac: mac,
            desktop: mac.ask.services.desktop,
            editing: $editing,
            target: "Finder",
            icon: nil,
            run: {}
        )
    }
}

extension DesktopAskTests {
    @Test("The setup of Ask has three rows: access, speech and a key that is off [control:desktop-setup-guide]")
    func setup() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        await mac.recheckPermissions()
        let options = mac.ask.services.preferences
        await options.speech.language.check(options.locale)
        let shortcut = mac.ask.services.shortcut
        #expect(shortcut.selection == .off)
        try guide(
            mac,
            "setup",
            ["Ask is on", "Accessibility", "Speech", "is ready", "Some code editors", "Talk to Vetro"]
        )
        #expect(windows.pressed.isEmpty)
        #expect(!mac.ask.services.desktop.isListening)
    }

    private func guide(_ mac: HostSessionController, _ name: String, _ words: [String]) throws {
        let view = AskSetupGuide(mac: mac)
        let text = try visibleText(of: view, expecting: words)
        #expect(text.showsAll, "\(text)")
        guard let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let root = URL(filePath: folder, directoryHint: .isDirectory)
        for (style, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            try hostPNG(of: view, in: appearance).write(to: root.appending(path: "mac-\(name)-\(style).png"))
        }
    }

    @Test("Before Ask is on, the card shows nine facts in three groups and one way to talk [control:desktop-turn-on]")
    func turnOnCard() throws {
        let mac = try makeMac()
        #expect(AskFacts.groups.map(\.title) == ["What Vetro reads", "What stays on this Mac", "What you decide"])
        #expect(AskFacts.groups.flatMap(\.facts).count == 9)
        try requestImage(mac, name: "turn-on", height: 620, expected: [
            "Talk to your Mac", "What Vetro reads", "What stays on this Mac", "What you decide", "Not Now",
            "Turn On and Talk"
        ])
        #expect(!mac.ask.isOn)
    }
}

extension DesktopAskTests {
    @Test("A tag names the proposed gesture and stays next to a small control at the screen edge")
    func tags() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Preview"
        await ask.find(on: mac)
        #expect(ask.highlightLabel == "Press")
        let options = mac.ask.services.preferences
        options.pointer = .tag
        options.tint = .violet
        let screen = CGRect(x: -900, y: 0, width: 900, height: 700)
        for atTop in [true, false] {
            let target = CGRect(x: -898, y: atTop ? 678 : 32, width: 14, height: 14)
            let tag = DesktopHighlight(
                target: target,
                visible: screen,
                style: options.pointer,
                tint: options.tint,
                thickness: options.thickness,
                label: ask.highlightLabel
            )
            #expect(tag.below == atTop && tag.frame.contains(target) && tag.frame.midX == target.midX)
            #expect(atTop ? tag.frame.minY < target.minY - 24 : tag.frame.maxY > target.maxY + 24)
        }
        let view = DesktopPreferencesView(mac: mac, options: options, tab: 1)
        let text = try visibleText(of: view, expecting: ["Press", "Preview", "Line width", "Glide between controls"])
        #expect(text.showsAll, "\(text)")
        if let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] {
            let root = URL(filePath: folder, directoryHint: .isDirectory)
            for (style, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let data = try hostPNG(of: view, in: appearance)
                try data.write(to: root.appending(path: "mac-pointer-\(style).png"))
            }
        }
    }
}

extension DesktopAskTests {
    @Test("Repeated desktop previews reach the intended decision without touching the sample app")
    func previewDecisions() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"]
        let requests = [
            "Click Preview", "Add text to Search", "Click Send", "Where is Preview?",
            "Read this window", "Create a folder called Trips", "What does Preview do?"
        ]
        var results = ["case,run,microseconds"]
        for run in 1 ... (folder == nil ? 1 : 30) {
            for (index, phrase) in requests.enumerated() {
                ask.reset()
                ask.words = phrase
                let start = ContinuousClock.now
                await ask.find(on: mac)
                let time = Int(start.duration(to: .now) / .microseconds(1))
                results.append("\(index),\(run),\(time)")
                switch (index, ask.phase) {
                case let (0, .review(item, .press, .exactName)): #expect(item.name == "Preview")
                case let (1, .text(item, .exactName)): #expect(item.name == "Search")
                case let (2, .show(item, .exactName)): #expect(item.name == "Send")
                case (3, .choose): #expect(ask.currentMode == .explore)
                case (4, .readConsent): #expect(ask.currentMode == .read)
                case (5, .files): #expect(ask.filing?.stage == .source)
                case let (6, .show(item, .exactName)): #expect(item.name == "Preview")
                default:
                    Issue.record("Unexpected first response to \(phrase): \(ask.phase)")
                    return
                }
            }
        }
        #expect(windows.pressed.isEmpty)
        #expect(windows.state.withLock { $0.typed.isEmpty && $0.scrolls.isEmpty })
        if let folder {
            let root = URL(filePath: folder, directoryHint: .isDirectory)
            try results.joined(separator: "\n").write(
                to: root.appending(path: "desktop-previews.csv"), atomically: true, encoding: .utf8
            )
        }
    }
}
