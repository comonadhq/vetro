import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("Two independent short-command retries may only stop or pause a review")
    func missedHalt() async throws {
        let commands = DesktopVoiceCommands(Locale(identifier: "en"))
        let samples = [Float](repeating: 0.2, count: 5200)
        for word in ["Stop", "Pause", "Resume", "Yes", "Choose two", "Approve"] {
            let heard = try await commands.transcribe(samples) { _, phrases in
                phrases == commands.vocabulary ? "Unclear" : word
            }
            #expect(heard == (["Stop", "Pause"].contains(word) ? word : ""))
        }
        let unsure = try await commands.transcribe(samples) { audio, phrases in
            if phrases == commands.vocabulary { return "Unknown" }
            return audio.count == 14000 ? "Stop" : "Pause"
        }
        #expect(unsure.isEmpty)
        let longer = try await commands.transcribe(samples) { _, phrases in
            phrases == commands.vocabulary ? "Stop at the station" : "Stop"
        }
        #expect(longer.isEmpty)
    }

    @Test("Short voice prompts also recognize previous phrases but never longer instructions")
    func spokenAlternatives() {
        func check(_ locale: String, _ prompt: String, _ original: String, _ action: DesktopVoiceCommands.Action) {
            let commands = DesktopVoiceCommands(Locale(identifier: locale))
            #expect(commands.vocabulary.contains(prompt))
            #expect(commands.action(prompt) == action && commands.action(original) == action)
            #expect(commands.action(original + " and click") == nil)
        }
        check("pt", "Parar", "Pare", .stop)
        check("ko", "계속", "재개", .resume)
        check("fr", "Option deux", "Choisis deux", .select(1))
        check("de", "Option zwei", "Wähle zwei", .select(1))
        let german = DesktopVoiceCommands(Locale(identifier: "de"))
        let french = DesktopVoiceCommands(Locale(identifier: "fr"))
        for sample in ["Option 6", "Option sechs", "Choisis six", "Wähle zehn", "Option 2.3", "Choisis 2 et 3"] {
            #expect(german.action(sample) == nil && french.action(sample) == nil)
        }
    }

    @Test("A second speech reading can halt or pause a review but cannot choose or resume it")
    func commandRetry() async throws {
        let controls = DesktopVoiceCommands(Locale(identifier: "en"))
        let samples: [Float] = [0, 0.001, 0.42, -0.3, 0, 0]
        for retry in ["Stop", "Pause", "Choose one", "Resume", "Yes"] {
            let result = try await controls.transcribe(samples) { audio, terms in
                #expect(terms == controls.vocabulary)
                return audio.count == 13603 ? "Did you hear that?" : retry
            }
            let allowed = retry == "Stop" || retry == "Pause"
            #expect(result == (allowed ? retry : ""))
        }
        for retry in ["Choose three", "Pause", "Yes"] {
            let result = try await controls.transcribe(samples) { audio, _ in
                audio.count == 13603 ? "Choose one" : retry
            }
            #expect(result.isEmpty)
        }
        let repeated = try await controls.transcribe(samples) { _, _ in "Choose two" }
        #expect(controls.action(repeated) == .select(1))
        let silence = try await controls.transcribe([0, 0, 0]) { _, _ in
            Issue.record("Silence reached the model")
            return "Choose one"
        }
        #expect(silence.isEmpty)
        let korean = DesktopVoiceCommands(Locale(identifier: "ko"))
        #expect(korean.action("세 번 선택.") == .select(2))
        #expect(korean.action("육번 선택.") == nil)
        #expect(korean.action("6 번 선택") == nil)
        #expect(korean.action("한 번 선택하고 보내") == nil)
        let chinese = DesktopVoiceCommands(Locale(identifier: "zh-Hant"))
        #expect(chinese.action("選擇 2。") == .select(1))
        #expect(chinese.action("暫停") == .pause)
        #expect(chinese.action("繼續") == .resume)
        #expect(chinese.action("選擇 六") == nil)
    }

    @Test("Dictation setup checks the language without recording and keeps the newest selection")
    func languageCheck() async {
        let speech = DesktopLanguageSetup()
        let locale = Locale(identifier: "en-GB")
        await speech.check(locale) { _ in
            await speech.check(Locale(identifier: "de-DE")) { .ready($0.identifier(.bcp47)) }
            return .missing("en-GB")
        }
        #expect(speech.status == .ready("de-DE"))
        let backend = FakeDictationBackend()
        speech.download(using: backend)
        #expect(!speech.busy && backend.totalStarts == 0)
        await speech.check(locale) { _ in .unavailable }
        speech.download(using: backend)
        #expect(!speech.busy && speech.status == .unavailable)
        #expect(backend.assets.state.withLock { $0.downloads.isEmpty })
    }

    @Test("A cancelled language download cannot mark a later selection ready")
    func languageDownload() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        let setup = options.speech.language
        let backend = FakeDictationBackend()
        let assets = backend.assets
        await setup.check(.current) { _ in .missing("de-DE") }
        setup.download(using: backend)
        setup.download(using: backend)
        try await waitUntil { assets.state.withLock { $0.downloads.count == 1 } }
        let callback = assets.state.withLock(\.progress)
        let progress = try #require(callback)
        progress(70)
        progress(15)
        #expect(setup.status == .downloading("de-DE", 70))
        mac.turnAsk(false)
        #expect(setup.status == .missing("de-DE") && !setup.busy)
        await setup.check(.current) { _ in .missing("ja-JP") }
        assets.finish()
        progress(100)
        #expect(setup.status == .missing("ja-JP"))
        mac.turnAsk(true)
        assets.state.withLock { $0.failure = .onDeviceAssetUnavailable }
        setup.download(using: backend)
        try await waitUntil { assets.state.withLock { $0.downloads.count == 2 } }
        assets.finish()
        try await waitUntil { !setup.busy }
        #expect(setup.status == .failed("ja-JP"))
        assets.state.withLock { $0.failure = nil }
        setup.download(using: backend)
        try await waitUntil { assets.state.withLock { $0.downloads.count == 3 } }
        progress(100)
        #expect(setup.status == .downloading("ja-JP", 0))
        assets.finish()
        try await waitUntil { !setup.busy }
        #expect(setup.status == .ready("ja-JP"))
        #expect(assets.state.withLock(\.downloads) == ["de-DE", "ja-JP", "ja-JP"])
        #expect(backend.totalStarts == 0 && backend.openedMicrophoneCount == 0)
    }

    @Test("Losing speech permission removes the recording while keeping words typed before it")
    func lostRecordingAccess() async throws {
        let draft = AskDraft()
        let backend = FakeDictationBackend()
        draft.text = "My request"
        draft.start(with: backend, locale: .current, recoverAudio: true) { true }
        defer { draft.clear() }
        try await waitUntil { draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Private phrase"))
        try await waitUntil { draft.text.contains("Private phrase") }
        session.emit(.interrupted(.permissionLost))
        try await waitUntil { !draft.isRecording }
        #expect(draft.text == "My request" && draft.partial.isEmpty)
        #expect(backend.totalStarts == 1 && session.cancelledCount == 1)
        #expect(draft.problem != nil)
    }

    enum InputChange: CaseIterable { case permissionLost, temporaryFailure, persistentFailure }

    @Test("A changing default microphone can take a second attempt to open", arguments: InputChange.allCases)
    func inputSettling(_ change: InputChange) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        mac.ask.services.preferences.listening = .continuous
        let backend = FakeDictationBackend()
        ask.dictate(on: mac, using: backend)
        try await waitUntil { ask.draft.phase == .listening }
        let first = try #require(backend.latestSession)
        first.emit(.finalized("Open Calendar"))
        if change == .permissionLost {
            backend.setPermission(.microphoneDenied)
        } else {
            backend.setStartError(.audioEngineFailed("Input changing"), once: change == .temporaryFailure)
        }
        first.emit(.interrupted(.audioUnavailable))
        try await waitUntil {
            !ask.draft.isRecording || (ask.draft.phase == .listening && backend.openedMicrophoneCount == 2)
        }
        let recovered = change == .temporaryFailure
        #expect(backend.totalStarts == (change == .permissionLost ? 2 : 3))
        #expect(backend.openedMicrophoneCount == (recovered ? 2 : 1))
        #expect(ask.draft.isRecording == recovered)
        #expect((ask.draft.problem == nil) == recovered)
        #expect(ask.words == (change == .permissionLost ? "" : "Open Calendar"))
        #expect(first.cancelledCount == 1)
        #expect(windows.pressed.isEmpty)
    }

    @Test("A spoken field value keeps instructions, corrections and punctuation as literal text")
    func spokenField() throws {
        let task = "Open Notes and fill the Details field with Call Sam then click Send; actually, wait."
        #expect(try DesktopPlan.make(task).steps.map(\.value) == [
            "Open Notes", "Type “Call Sam then click Send; actually, wait.” into Details"
        ])
        #expect(try DesktopPlan.make("Set the town field to Bath").steps.map(\.value) == ["Type “Bath” into town"])
        #expect(try DesktopPlan.make("Set the town field to “Bath” then click Preview").steps.map(\.value) == [
            "Type “Bath” into town", "click Preview"
        ])
        #expect(try DesktopPlan.make("Set the volume to low").steps.map(\.value) == ["Set the volume to low"])
        #expect(throws: AskPlan.Problem.self) { try DesktopPlan.make("Fill the Subject field with “Incomplete") }
    }

    @Test("Repeated field names require a choice and preserve the selected literal", arguments: [true, false])
    func duplicateFields(spoken: Bool) async throws {
        let mac = try makeMac(model: FixedAnswer("Title (text field)"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Addresses", [
            FakePart(role: "AXTextField", title: "Title").placed(x: 32, y: 45),
            FakePart(role: "AXTextField", title: "City:").placed(x: 32, y: 97),
            FakePart(role: "AXTextField", title: "City").placed(x: 32, y: 149)
        ])])
        let value = spoken ? "New York" : "New “York” City"
        desktop.words = spoken ? "Please fill the City field with \(value)" : "Type \"\(value)\" into City"
        await desktop.find(on: mac)
        guard case let .choose(fields, .exactName) = desktop.phase else {
            Issue.record("Both city fields should appear")
            return
        }
        #expect(fields.map(\.name) == ["City:", "City"])
        let selected = try #require(fields.last)
        desktop.choose(selected, on: mac)
        #expect(desktop.phase == .review(selected, .type(value), .exactName))
        #expect(windows.state.withLock { $0.typed.isEmpty })
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["City: \(value)"])
    }

    @Test("A named destination wins over a model guess and keeps the entire quoted value")
    func namedDestination() async throws {
        let mac = try makeMac(model: FixedAnswer("Title (text field)"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Appointment", [
            FakePart(role: "AXTextField", title: "Title").placed(x: 32, y: 45),
            FakePart(role: "AXTextField", title: "Location:").placed(x: 32, y: 97),
            FakePart(role: "AXTextField", title: "Invitees").placed(x: 32, y: 149)
        ])])
        let value = "Room 4, then Hall A; actually B"
        desktop.words = "Write \"\(value)\" as the place, type it in the Location field."
        await desktop.find(on: mac)
        guard case let .review(field, .type(text), .exactName) = desktop.phase else {
            Issue.record("The destination should be Location")
            return
        }
        #expect(field.name == "Location:" && text == value && desktop.remaining.isEmpty)
        #expect(windows.state.withLock { $0.typed.isEmpty })
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Location:: \(value)"])
    }

    @Test("A missing named field cannot redirect text to the model's favorite field", arguments: [
        "Put “Room 4” into Location",
        "Fill the Location field with “Room 4”",
        "Write \"Room 4\" as the place, type it in Location",
        "Set the Building name to “Room 4”"
    ])
    func absentDestination(_ command: String) async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = command
        await desktop.find(on: mac)
        #expect(desktop.phase == .ended(.nothingFound))
        #expect(desktop.canEdit)
        #expect(windows.state.withLock { $0.typed.isEmpty })
    }

    @Test("Consecutive fields stay with the original form even when another has the same title")
    func replacedForm() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.continuePlan = false
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let form = FakePart.window("Appointment", [
            FakePart(role: "AXTextField", title: "Title").placed(x: 32, y: 45),
            FakePart(role: "AXTextField", title: "Location").placed(x: 32, y: 97)
        ])
        windows.show([form])
        desktop.words = "Set Title to “Lunch” and fill Location with “Terrace”"
        await desktop.find(on: mac)
        await desktop.approve(on: mac)
        try #require(windows.state.withLock { $0.typed } == ["Title: Lunch"])
        windows.open(form)
        await desktop.next(on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(desktop.remaining.isEmpty)
        #expect(windows.state.withLock { $0.typed } == ["Title: Lunch"])
    }

    @Test("A single mail request separates the headers and protects the literal body")
    func addressedMessage() throws {
        let mail = "Open Mail and draft an email to sam@example.org with subject “Tea then coffee”"
            + " saying See you at 3, actually 4; then click Send"
        #expect(try DesktopPlan.make(mail).steps.map(\.value) == [
            "Open Mail", "Menu New Message", "Type “sam@example.org” into To",
            "Type “Tea then coffee” into Subject", "Type “See you at 3, actually 4; then click Send” into Body"
        ])
        let note = "Compose a message to “Sam Jones” saying \"Meet after lunch\" then read this window"
        #expect(try DesktopPlan.make(note).steps.map(\.value) == [
            "Menu New Message", "Type “Sam Jones” into To", "Type “Meet after lunch” into Body", "read this window"
        ])
        let subject = "Write an email with the subject Travel expenses saying Visit https://example.org"
        #expect(try DesktopPlan.make(subject).steps.map(\.value) == [
            "Menu New Message", "Type “Travel expenses” into Subject", "Type “Visit https://example.org” into Body"
        ])
        for malformed in [
            "Draft an email to “Sam saying Try again",
            "Draft an email to Sam with subject \"\" saying See you",
            "Draft a message to Sam; click Send saying Thanks",
            "Draft an email to Sam saying “Meeting” into Search"
        ] {
            #expect(throws: AskPlan.Problem.self) { try DesktopPlan.make(malformed) }
        }
    }

    @Test(
        "All three fields get separate reviews and a second draft cannot receive the next field",
        arguments: [false, true]
    )
    func messageReviews(replace: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.continuePlan = false
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let form = FakePart.window("New Message", [
            FakePart(role: "AXTextField", title: "To:").placed(x: 32, y: 45),
            FakePart(role: "AXTextField", title: "Subject:").placed(x: 32, y: 97),
            FakePart(role: "AXTextArea", title: "Message Body").placed(x: 32, y: 149),
            .button("Send").placed(x: 32, y: 215)
        ])
        windows.show([form])
        let request = "Draft an email to sam@example.org with subject Tickets saying Train at 9 then call me"
        let steps = try DesktopPlan.make(request).steps
        try #require(steps.first?.value == "Menu New Message")
        desktop.words = steps.dropFirst().map(\.value).joined(separator: "; ")
        await desktop.find(on: mac)
        let expected = [
            ("To:", "sam@example.org"),
            ("Subject:", "Tickets"),
            ("Message Body", "Train at 9 then call me")
        ]
        var received: [String] = []
        for (name, text) in expected {
            guard case let .review(item, .type(value), .exactName) = desktop.phase else {
                Issue.record("Missing review for \(name)")
                return
            }
            #expect(item.name == name && value == text)
            #expect(windows.state.withLock { $0.typed } == received)
            if name == "Subject:" {
                try requestImage(
                    mac,
                    name: "subject",
                    height: 496,
                    expected: ["Tickets", "Approve Step", "Edit", "Train at 9"]
                )
            }
            await desktop.approve(on: mac)
            await desktop.approve(on: mac)
            received.append("\(name): \(text)")
            #expect(windows.state.withLock { $0.typed } == received)
            if replace { windows.open(form) }
            await desktop.next(on: mac)
            if replace {
                #expect(desktop.phase == .ended(.changed))
                break
            }
        }
        #expect(windows.pressed.isEmpty && desktop.remaining.isEmpty)
        #expect(windows.state.withLock { $0.typed } == received)
    }

    @Test("A model cannot put a missing address or subject into Search", arguments: ["To", "Subject", "Body"])
    func missingMessageField(_ field: String) async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Type “Private” into \(field)"
        await desktop.find(on: mac)
        #expect(desktop.phase == .ended(.nothingFound))
        #expect(desktop.canEdit)
        #expect(windows.state.withLock { $0.typed.isEmpty })
    }

    @Test(
        "A visible field on the old window loses approval when another draft takes focus",
        arguments: [false, true]
    )
    func focusDuringReview(rename: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("First draft", [
            FakePart(role: "AXTextField", title: "Subject").placed(x: 34, y: 54)
        ])])
        desktop.words = "Type “Tickets” into Subject"
        await desktop.find(on: mac)
        guard case .review = desktop.phase else {
            Issue.record("Expected the field review")
            return
        }
        if rename {
            windows.edit("AXWindow") { $0.title = "Another draft" }
        } else {
            windows.open(.window("First draft", [
                FakePart(role: "AXTextField", title: "Subject").placed(x: 450, y: 290)
            ]))
        }
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed.isEmpty })
        #expect(desktop.phase == .ended(.changed))
    }
}
