import AppKit
import AskEngine
import AVFAudio
import CoreProtocol
import SwiftUI
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("Dictation keeps the active microphone channel when a stereo downmix would erase speech")
    func microphoneChannels() throws {
        let input = MacAudioInput(uid: "", echo: false)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let audio = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256))
        let tracks = try #require(audio.floatChannelData)
        audio.frameLength = 256
        for frame in 0 ..< 256 {
            tracks[0][frame] = 0
            tracks[1][frame] = frame.isMultiple(of: 2) ? 0.24 : -0.24
        }
        input.prepareForSpeech(audio)
        #expect(input.level > 0.5)
        #expect(tracks[0][0] == 0.24 && tracks[1][0] == 0.24)
        for frame in 0 ..< 256 { tracks[0][frame] = -tracks[1][frame] }
        input.prepareForSpeech(audio)
        #expect(tracks[0][1] == -0.24 && tracks[1][1] == -0.24)
    }

    @Test("A system input change needs the wake phrase again, and a selected device never falls back")
    func wakeInputChange() async throws {
        for pinned in [false, true] {
            let mac = try makeMac()
            mac.turnAsk(true)
            let ask = mac.ask.services.desktop
            defer { ask.reset() }
            mac.ask.services.preferences.input = pinned ? "Studio mic" : ""
            mac.ask.services.preferences.listening = .wake
            let backend = FakeDictationBackend()
            ask.dictate(on: mac, using: backend)
            try await waitUntil { ask.draft.phase == .listening }
            let first = try #require(backend.latestSession)
            first.emit(.finalized("Hey Vetro"))
            first.emit(.volatile("Incomplete"))
            try await waitUntil { ask.draft.partial == "Incomplete" }
            first.emit(.interrupted(.audioUnavailable))
            try await waitUntil { backend.openedMicrophoneCount == 2 || !ask.draft.isRecording }
            #expect(backend.openedMicrophoneCount == (pinned ? 1 : 2))
            if !pinned, ask.draft.isRecording {
                try #require(ask.waitingForWake && ask.draft.partial.isEmpty)
                backend.latestSession?.emit(.finalized("Background conversation"))
                backend.latestSession?.emit(.finalized("Hey Vetro, Preview"))
                try await waitUntil { ask.words == "Preview" }
                #expect(windows.pressed.isEmpty)
            }
        }
    }

    @Test("A missing page can request one lookup without enabling it during a normal search")
    func missingPage() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.google.Chrome"), name: "Browser"),
            opensWebPages: true
        )
        windows.show([.window("Tickets", [.button("Reload").placed(x: 110, y: 50)])])
        let changes = Mutex<[Bool]>([])
        windows.state.withLock { state in
            state.pageAccess = PageAccess(enabled: { false }, change: { [weak windows] enabled in
                changes.withLock { $0.append(enabled) }
                if enabled {
                    let page = FakePart(role: "AXWebArea", parts: [.button("Track parcel").placed(x: 80, y: 150)])
                    windows?.changeFirst([.window("Tickets", [page])])
                }
                return true
            })
        }
        ask.words = "Click Track parcel then Show More"
        await ask.find(on: mac)
        try #require(ask.canEdit)
        try requestImage(mac, name: "page-controls", height: 405, expected: [
            "Track parcel", "Find Page Controls", "Edit Request"
        ])
        #expect(changes.withLock { $0 }.isEmpty)
        await ask.findPageControls(on: mac)
        #expect(changes.withLock { $0 } == [true, false])
        guard case let .show(target, .exactName) = ask.phase else {
            Issue.record("A web button needs a manual click, got \(ask.phase)")
            return
        }
        #expect(target.name == "Track parcel" && target.isMadeByPage)
        #expect(ask.remaining.first?.value == "Show More")
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
    }

    enum OCRControl: CaseIterable { case confirmed, offset, otherName, revoked }

    enum PageChange: CaseIterable {
        case document, prompt, lock, active, openPage, duringRead, failed, restore

        var expected: [Bool] {
            switch self {
            case .duringRead: [true, false]
            case .failed: [true]
            case .restore: [true, false, false]
            default: []
            }
        }
    }

    @Test("A page lookup respects the window and restores its setting", arguments: PageChange.allCases)
    func pageChange(_ sample: PageChange) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let changes = Mutex<[Bool]>([])
        let checks = Mutex(0)
        let page = FakePart(role: "AXWebArea", parts: [.button("Next").placed(x: 80, y: 150)])
        let shown = FakePart.window("Board", [page])
        windows.show([.window("Board")])
        windows.state.withLock { state in
            state.pageAccess = PageAccess(enabled: { [weak windows] in
                checks.withLock { $0 += 1 }
                if sample == .active { windows?.changeFirst([shown]) }
                return sample == .active
            }, change: { [weak windows] enabled in
                changes.withLock { $0.append(enabled) }
                if enabled {
                    windows?.changeFirst([sample == .duringRead ? .window("Private", [page]) : shown])
                }
                return enabled ? sample != .failed : sample != .restore
            })
        }
        ask.words = "Click Next"
        await ask.find(on: mac)
        try #require(ask.pageOffer != nil)
        switch sample {
        case .document: windows.show([.window("Board")])
        case .prompt: windows.changeFirst([.window("Board", [.sheet([.button("Confirm")])])])
        case .lock: power.setScreenLocked(true)
        case .openPage: windows.changeFirst([shown])
        default: break
        }
        await ask.findPageControls(on: mac)
        #expect(changes.withLock { $0 } == sample.expected)
        if sample == .active { #expect(checks.withLock { $0 } == 1) }
        if sample == .openPage { #expect(checks.withLock { $0 } == 0) }
        if sample == .active || sample == .openPage {
            guard case .show = ask.phase else {
                Issue.record("Missing page highlight")
                return
            }
        } else {
            #expect(ask.request == nil)
        }
        #expect(windows.pressed.isEmpty)
    }

    @Test("A scanned word needs a matching accessible button at its location", arguments: OCRControl.allCases)
    func scannedControl(_ sample: OCRControl) async throws {
        let label = Text("Preview").font(.system(size: 34)).foregroundStyle(.black).padding(30).background(.white)
        let data = try hostPNG(of: label, in: .aqua)
        let image = try #require(NSBitmapImageRep(data: data)?.cgImage)
        let frame = CGRect(x: -600, y: 30, width: 380, height: 220)
        let result = await DesktopImageReader.recognize(image, frame: frame)
        let reading = try #require(result)
        let row = try #require(reading.answer("Preview").rows.first)
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let control = FakePart(
            role: "AXButton",
            title: sample == .otherName ? "Show More" : "Preview",
            frame: CGRect(x: frame.midX - 100, y: sample == .offset ? 40 : frame.midY - 30, width: 200, height: 60)
        )
        windows.show([FakePart(role: "AXWindow", title: "Contract", frame: frame, parts: [control])])
        ask.words = "Click the picture of a draft"
        await ask.find(on: mac)
        await ask.findInWindow(on: mac)
        await ask.inspect(on: mac, image: false)
        let request = try #require(ask.request)
        try #require(request.inspection?.imageArea == frame && request.visualSearch)
        ask.words = "Preview"
        ask.phase = .reading(reading)
        if sample == .revoked { mac.ask.services.assistant.setShowOnly(true) }
        await ask.checkRow(row, on: mac)
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        if sample == .confirmed {
            guard case let .choose(items, _) = ask.phase, let item = items.first else {
                Issue.record("Missing real button")
                return
            }
            ask.choose(item, on: mac)
            #expect(ask.phase == .review(item, .press, .exactName))
        } else {
            #expect(ask.phase == .reading(reading))
        }
    }

    @Test(
        "Each displayed voice phrase is selectable only as a complete phrase",
        arguments: ["en", "es", "fr", "de", "it", "pt", "ko", "ja", "zh", "ru"]
    )
    func controlLanguage(_ language: String) {
        let commands = DesktopVoiceCommands(Locale(identifier: language))
        #expect(commands.choices.count == 5 && commands.vocabulary.count == 13)
        for other in commands.vocabulary.suffix(5) {
            #expect(commands.action(other) == nil)
        }
        #expect(commands.action(commands.pause) == .pause)
        #expect(commands.action(commands.resume) == .resume)
        #expect(commands.action(commands.stop) == .stop)
        for (index, title) in commands.choices.enumerated() {
            #expect(commands.action("Vetro, " + title + ".") == .select(index))
            #expect(commands.action(title + " then send") == nil)
        }
        for words in ["yes", "approve", "go ahead", "1", "choose 0", "choose 10", "stop recording tomorrow"] {
            #expect(commands.action(words) == nil)
        }
    }

    enum VisualChange: CaseIterable { case untouched, covered, renamed, newDocument, guideOnly, locked, guarded }

    @Test(
        "A visible row can lead to a verified button but never authorizes a press",
        arguments: VisualChange.allCases
    )
    func visualControl(_ change: VisualChange) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let title = change == .guarded ? "Send" : "Preview"
        let document = FakePart(
            role: "AXWindow",
            title: "Things to do",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [
                .text("Train tickets").placed(x: 80, y: 100), .button(title).placed(x: 280, y: 100),
                .button("Show More").placed(x: 280, y: 210)
            ]
        )
        windows.show([document])
        ask.words = "Click Train tickets then Show More"
        await ask.find(on: mac)
        await ask.findInWindow(on: mac)
        await ask.inspect(on: mac, image: false)
        guard case let .reading(reading) = ask.phase, let row = reading.rows.first else {
            Issue.record("Missing row")
            return
        }
        if change == .guideOnly { mac.ask.services.assistant.setShowOnly(true) }
        if change == .covered { windows.cover() }
        if change == .newDocument { windows.open(document) }
        if change == .locked { power.setScreenLocked(true) }
        await ask.checkRow(row, on: mac)
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        if change == .guideOnly || change == .covered || change == .newDocument || change == .locked {
            #expect(ask.phase == .reading(reading) || !ask.isBusy)
            return
        }
        guard case let .choose(controls, _) = ask.phase, controls.count == 1, let item = controls.first else {
            Issue.record("Expected the verified control in this row")
            return
        }
        if change == .untouched {
            try requestImage(mac, name: "row-controls", height: 385, expected: [
                "Controls in this row", "Train tickets", "Preview", "Step 1 of 2", "Stop"
            ])
        }
        ask.choose(item, on: mac)
        if change == .renamed { windows.edit("AXStaticText") { $0.text = "Another trip" } }
        if change == .guarded { #expect(ask.phase == .show(item, .exactName)) }
        await ask.approve(on: mac)
        #expect(windows.pressed == (change == .untouched ? ["Preview"] : []))
        if change == .untouched { #expect(ask.remaining.first?.value == "Show More") }
    }

    enum Update: CaseIterable { case ready, transient, disabled, unchanged, replaced, repeatStep }

    @Test("Only a stable layout can preview the next control after a press", arguments: Update.allCases)
    func nextControl(_ update: Update) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.continuePlan = update != .disabled
        let ask = mac.ask.services.desktop
        defer {
            windows.state.withLock { $0.afterPress = nil }
            ask.reset()
        }
        let next = update == .repeatStep ? "Preview" : "Show Details"
        ask.words = "Preview then " + next
        await ask.find(on: mac)
        let final = FakePart.window("Letter", [.button(next).placed(x: 340, y: 160)])
        windows.state.withLock { state in
            state.afterPress = { [windows] in
                switch update {
                case .unchanged: break
                case .replaced: windows.open(final)
                case .transient:
                    windows.changeFirst([final])
                    Task {
                        try? await Task.sleep(for: .milliseconds(105))
                        windows.changeFirst([.window("Letter", [.button("Send")])])
                    }
                default: windows.changeFirst([final])
                }
            }
        }
        await ask.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
        if update == .ready {
            guard case let .review(item, .press, .exactName) = ask.phase else {
                Issue.record("A new stable control should be ready to review, got \(ask.phase)")
                return
            }
            #expect(item.name == next && ask.number == 2)
        } else {
            #expect(!ask.isBusy && ask.remaining.first?.value == next)
        }
    }

    private func movePreview() {
        windows.state.withLock { state in
            guard let key = state.parts.first(where: { $0.value.title == "Preview" })?.key else { return }
            state.frames[key] = CGRect(x: 580, y: 350, width: 130, height: 32)
        }
    }

    @Test("A moved button needs a fresh selection and approval in the same document")
    func movedControl() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Preview then Search"
        await ask.find(on: mac)
        movePreview()
        await ask.approve(on: mac)
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        guard case let .choose(choices, .exactName) = ask.phase, choices.count == 1,
              let button = choices.first else {
            Issue.record("No new location to review, got \(ask.phase)")
            return
        }
        #expect(ask.frame(of: button)?.minX == 580)
        #expect(ask.remaining.first?.value == "Search")
        try requestImage(mac, name: "moved", height: 370, expected: [
            "Preview moved", "Check the new location", "Step 1 of 2", "Stop"
        ])
        ask.choose(button, on: mac)
        #expect(ask.phase == .review(button, .press, .exactName))
        #expect(windows.pressed.isEmpty)
        await ask.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
        await ask.next(on: mac)
        if case .text = ask.phase { return }
        Issue.record("Lost the following step")
    }

    enum LayoutChange: CaseIterable { case duplicate, replaced, retitled, covered, locked, question, switched }

    @Test(
        "A different control, covered target or a new question cannot inherit the review",
        arguments: LayoutChange.allCases
    )
    func invalidMove(_ change: LayoutChange) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Preview then Search"
        await ask.find(on: mac)
        movePreview()
        switch change {
        case .duplicate: windows.edit("AXButton") { $0.title = "Preview" }
        case .replaced: windows.changeFirst([.window("Letter", [.button("Preview").placed(x: 580, y: 350)])])
        case .retitled: windows.edit("AXWindow") { $0.title = "Draft" }
        case .covered: windows.cover()
        case .locked: power.setScreenLocked(true)
        case .question: windows.open(.window("Confirm", isModal: true, [.button("Preview")]))
        case .switched: front.front = nil
        }
        await ask.approve(on: mac)
        #expect(!ask.isBusy && ask.remaining.isEmpty)
        #expect(windows.pressed.isEmpty)
    }

    @Test("A second step waits for content even with a visible toolbar", arguments: [false, true])
    func delayedControls(replaceWindow: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Preview then Search"
        await ask.find(on: mac)
        await ask.approve(on: mac)
        windows.changeFirst([.window("Letter", [.button("Back")])])
        let task = Task {
            try await Task.sleep(for: .milliseconds(135))
            let loaded = FakePart.window("Letter", [.button("Back"), FakePart(role: "AXTextField", title: "Search")])
            if replaceWindow { windows.open(loaded) } else { windows.changeFirst([loaded]) }
        }
        await ask.next(on: mac)
        try await task.value
        #expect(windows.pressed == ["Preview"])
        if replaceWindow {
            #expect(ask.phase == .ended(.changed))
        } else {
            guard case let .text(item, .exactName) = ask.phase else {
                Issue.record("Lost delayed field, got \(ask.phase)")
                return
            }
            #expect(item.name == "Search")
        }
    }
}

extension DesktopAskTests {
    @Test("A spoken number selects exactly the displayed choice and leaves approval to the person")
    func voiceChoice() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        windows.show([.window("Documents", [
            .button("Preview").placed(x: 20, y: 100), .button("Preview").placed(x: 750, y: 620)
        ])])
        ask.words = "Click Preview"
        await ask.find(on: mac)
        guard case let .choose(items, _) = ask.phase, items.count == 2 else {
            Issue.record("Expected a choice")
            return
        }
        #expect(ask.voiceEdge(hoveringApproval: true) == .unlit)
        let backend = FakeDictationBackend()
        ask.listenForCommands(on: mac, using: backend)
        try await waitUntil { ask.commands.phase == .listening }
        #expect(ask.voiceEdge(hoveringApproval: true) == .listening)
        let session = try #require(backend.latestSession)
        session.emit(.volatile("Choose one"))
        session.emit(.finalized("Approve 1"))
        session.emit(.finalized("Choose 3"))
        session.emit(.finalized("Choose 1 and press it"))
        try requestImage(mac, name: "spoken-choice", height: 425, expected: [
            "Choose one", "Preview", "Stop"
        ])
        session.emit(.finalized("Choose two."))
        try await waitUntil { ask.phase == .review(items[1], .press, .exactName) }
        #expect(ask.voiceEdge(hoveringApproval: true) == .approval)
        #expect(ask.voiceEdge(hoveringApproval: false) == .listening)
        #expect(ask.frame(of: items[1])?.minY == 620 && windows.pressed.isEmpty)
        session.emit(.finalized("Yes, approve"))
        session.emit(.finalized("Stop"))
        try await waitUntil { !ask.isBusy }
        #expect(windows.pressed.isEmpty && ask.commands.text.isEmpty)
    }

    @Test("Local voice commands respect the language and reject a spoken approval")
    func localizedCommands() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        mac.ask.services.preferences.language = "es-ES"
        ask.words = "Preview"
        await ask.find(on: mac)
        let backend = FakeDictationBackend()
        ask.listenForCommands(on: mac, using: backend)
        try await waitUntil { ask.commands.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Sí, aceptar"))
        session.emit(.finalized("Vetro, pausa."))
        try await waitUntil { ask.isPaused }
        session.emit(.finalized("Reanudar"))
        try await waitUntil { ask.canPause }
        session.emit(.finalized("Detente"))
        try await waitUntil { !ask.isBusy }
        #expect(windows.pressed.isEmpty && !ask.commands.isRecording)
    }
}
