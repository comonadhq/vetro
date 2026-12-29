import AppKit
import AskEngine
import CoreProtocol
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    enum NavigationTarget: CaseIterable { case preview, named, duplicate, guarded, field }

    @Test("A named navigation goal can only use a single eligible control", arguments: NavigationTarget.allCases)
    func navigationTarget(_ target: NavigationTarget) async throws {
        let mac = try makeMac(model: UnrelatedPlan())
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = .plan
        ask.words = "Show a preview"
        switch target {
        case .preview: break
        case .named:
            windows.show([.window("Reader", [.button("Next Page").placed(x: 100, y: 100)])])
            ask.words = "Press Next Page"
        case .duplicate:
            windows.show([.window("Letter", [.button("Preview"), .button("Preview")])])
        case .guarded:
            windows.show([.window("Letter", [.button("Buy")])])
            ask.words = "Buy"
        case .field: ask.words = "Search"
        }
        await ask.find(on: mac)
        if target == .preview || target == .named {
            guard case let .suggestion(route) = ask.phase else {
                Issue.record("No direct plan for \(target)")
                return
            }
            #expect(route.steps == [target == .preview ? "Preview" : "Next Page"])
        } else {
            #expect(ask.phase == .ended(.unclear))
        }
        #expect(windows.pressed.isEmpty)
    }

    @Test("A dictated note keeps corrections, separators and app names in the body")
    func composePlan() throws {
        let command = "Open Notes and create a note saying Collect tickets, actually two, then open Mail; press Send"
        #expect(try DesktopPlan.make(command).steps.map(\.value) == [
            "Open Notes", "Menu New Note", "Type “Collect tickets, actually two, then open Mail; press Send”"
        ])
        let text = "Make a new document saying “Side A then side B” then read this window"
        #expect(try DesktopPlan.make(text).steps.map(\.value) == [
            "Menu New Document", "Type “Side A then side B”", "read this window"
        ])
        #expect(try DesktopPlan.make("Draft an email saying Please send the plan").steps.map(\.value) ==
            ["Menu New Message", "Type “Please send the plan”"])
        let literal = "Type “Create a note saying shop then walk” into Search"
        #expect(try DesktopPlan.make(literal).steps.map(\.value) == [literal])
        #expect(throws: AskPlan.Problem.self) { try DesktopPlan.make("Create a note saying “Unfinished") }
    }

    @Test("New Note uses an exact menu command before offering the text")
    func newNote() async throws {
        let menus = FakeMenus([FakeItem("File", items: [
            FakeItem("New Note", action: "newNote:"), FakeItem("New Note Folder")
        ])])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Create a note saying Book train tickets then call Kim"
        await desktop.find(on: mac)
        guard case let .menuReview(item) = desktop.phase else {
            Issue.record("Expected the New Note menu")
            return
        }
        #expect(item.command.title == "New Note" && menus.pressed.isEmpty)
        await desktop.approveMenu(on: mac)
        #expect(menus.pressed == ["New Note"])
        #expect(desktop.remaining.map(\.value) == ["Type “Book train tickets then call Kim”"])
    }

    @Test("A draft with no field name waits for a choice and a separate review", arguments: [false, true])
    func draftTarget(changed: Bool) async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([.window("Draft", [
            FakePart(role: "AXTextField", title: "Search").placed(x: 30, y: 50),
            FakePart(role: "AXTextArea", title: "Body").placed(x: 30, y: 115),
            .button("Send").placed(x: 30, y: 162)
        ])])
        desktop.words = "Type “Book train tickets then call Kim”"
        await desktop.find(on: mac)
        guard case let .choose(fields, .exactName) = desktop.phase else {
            Issue.record("Expected a field choice")
            return
        }
        #expect(fields.map(\.name) == ["Search", "Body"])
        let body = try #require(fields.last)
        desktop.choose(body, on: mac)
        #expect(desktop.phase == .review(body, .type("Book train tickets then call Kim"), .exactName))
        #expect(windows.state.withLock { $0.typed.isEmpty })
        if changed { windows.edit("AXTextArea") { $0.title = "Private" } } else {
            try requestImage(mac, name: "draft", height: 404, expected: ["Body", "Book train", "Approve Step", "Edit"])
        }
        await desktop.approve(on: mac)
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == (changed ? [] : ["Body: Book train tickets then call Kim"]))
        #expect(windows.pressed.isEmpty)
    }

    @Test("A website in a draft is text, including when the field has a name", arguments: [true, false])
    func draftAddress(named: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let literal = "Try https://example.org/?x=1 then open Mail"
        desktop.words = "Type “\(literal)”" + (named ? " into Search" : "")
        await desktop.find(on: mac)
        if !named {
            guard case let .choose(fields, _) = desktop.phase, fields.count == 1, let field = fields.first else {
                Issue.record("Choose the field even if there is only one")
                return
            }
            desktop.choose(field, on: mac)
        }
        guard case let .review(field, .type(body), _) = desktop.phase else {
            Issue.record("Missing text review")
            return
        }
        #expect(field.name == "Search" && body == literal && desktop.remaining.isEmpty)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed.isEmpty })
    }

    @Test("A missing New Note menu leaves the note available to edit")
    func missingCompositionMenu() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("New Note Folder")])])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Create a note saying Buy apples"
        await desktop.find(on: mac)
        try #require(desktop.canEdit)
        desktop.edit(on: mac)
        #expect(try desktop.preview.get().steps.map(\.value) == ["Menu New Note", "Type “Buy apples”"])
        #expect(menus.pressed.isEmpty)
    }
}

private struct UnrelatedPlan: DesktopPlanner {
    let state = AskModelState.ready
    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? { nil }
    func steps(for _: String, options _: [String]) async throws -> [String] {
        Issue.record("A direct match was sent to the model")
        return ["Scroll up"]
    }
}

extension DesktopAskTests {
    enum AfterAnswer: CaseIterable {
        case next, highlight, rename, replacement, locked, stop, refreshReplacement, pauseReplacement, guideOnly
    }

    @Test(
        "Each answer waits for Continue and stays with its own window",
        arguments: [true, false],
        AfterAnswer.allCases
    )
    func answerThenReview(reading: Bool, change: AfterAnswer) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.continuePlan = true
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let document = FakePart(
            role: "AXWindow",
            title: "Itinerary",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [
                .text("Rail ticket").placed(x: 24, y: 52), .text("£24.60").placed(x: 204, y: 52),
                .button("Preview").placed(x: 24, y: 115)
            ]
        )
        windows.show([document])
        try await previewAnswer(on: mac, reading: reading)
        try await afterAnswer(change, on: mac, document: document, reading: reading)
        await desktop.next(on: mac)
        #expect(windows.pressed.isEmpty && desktop.remaining.isEmpty)
        if [AfterAnswer.next, .highlight].contains(change) {
            guard case let .review(button, .press, _) = desktop.phase else {
                Issue.record("Missing next review")
                return
            }
            #expect(button.name == "Preview" && desktop.number == 2)
            await desktop.approve(on: mac)
            #expect(windows.pressed == ["Preview"])
        } else {
            #expect(!desktop.isBusy && desktop.words.isEmpty)
        }
    }

    private func afterAnswer(
        _ change: AfterAnswer, on mac: HostSessionController, document: FakePart, reading: Bool
    ) async throws {
        let desktop = mac.ask.services.desktop
        switch change {
        case .next:
            let expected = [reading ? "24.60" : "Found Preview", "click Preview", "Continue", "Stop"]
            try requestImage(
                mac,
                name: reading ? "read-next" : "explore-next",
                height: reading ? 390 : 482,
                expected: expected
            )
        case .highlight:
            if case let .choose(items, _) = desktop.phase, let item = items.first {
                desktop.choose(item, on: mac)
            } else {
                await desktop.inspect(on: mac, image: false)
            }
        case .rename: windows.edit("AXWindow") { $0.title = "Another trip" }
        case .replacement: windows.open(document)
        case .locked: power.setScreenLocked(true)
        case .stop: desktop.cancel()
        case .guideOnly: mac.ask.services.preferences.guided["com.example.letter"] = "Letter"
        case .pauseReplacement:
            desktop.pause(on: mac)
            #expect(reading || desktop.isPaused)
            windows.open(document)
            await desktop.resume(on: mac)
        case .refreshReplacement:
            let before = windows.state.withLock { $0.rolesOfReadTexts.count }
            windows.open(document)
            if reading { await desktop.inspect(on: mac, image: false) } else { await desktop.refreshControls(on: mac) }
            #expect(windows.state.withLock { $0.rolesOfReadTexts.count } == before)
        }
    }

    private func previewAnswer(on mac: HostSessionController, reading: Bool) async throws {
        let desktop = mac.ask.services.desktop
        let query = reading ? "Total rail" : "Where is Preview?"
        desktop.words = query + " then click Preview"
        await desktop.find(on: mac)
        if reading {
            try #require(desktop.phase == .readConsent)
            await desktop.next(on: mac)
            try #require(desktop.phase == .readConsent)
            await desktop.inspect(on: mac, image: false)
            guard case let .reading(result) = desktop.phase else {
                Issue.record("Missing reading")
                return
            }
            #expect(result.answer(query).title == "£24.60 across 1 visible row")
        } else {
            try #require(desktop.overview?.total == 1)
        }
        try #require(desktop.remaining.map(\.value) == ["click Preview"])
        await desktop.approve(on: mac)
    }
}

extension DesktopAskTests {
    @Test("Reading a numbered row never substitutes a different line even when a model insists")
    func readSpecificRow() async throws {
        let mac = try makeMac(model: FixedAnswer("Coach B"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([FakePart(
            role: "AXWindow",
            title: "Ticket",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [
                .text("Departure 10:42").placed(x: 10, y: 60), .text("Arrival 12:35").placed(x: 10, y: 122),
                .text("Coach B").placed(x: 10, y: 202)
            ]
        )])
        desktop.words = "Read the second row"
        await desktop.find(on: mac)
        try #require(desktop.phase == .readConsent)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        await desktop.inspect(on: mac, image: false)
        guard case let .reading(reading) = desktop.phase else {
            Issue.record("Missing ticket")
            return
        }
        for words in ["What does row 2 say?", "Read the second row", "Read line two"] {
            #expect(reading.answer(words).rows.map(\.text) == ["Arrival 12:35"])
        }
        #expect(reading.answer("Read the last row").rows.map(\.text) == ["Coach B"])
        desktop.words = "What does row 4 say?"
        await desktop.suggestRow(on: mac)
        guard case let .reading(updated) = desktop.phase else { return }
        #expect(updated.answer(desktop.words).rows.isEmpty)
        let partial = DesktopReading(reading.rows.flatMap(\.cells), image: false, partial: true)
        #expect(partial.answer("Read the last row").rows.isEmpty)
        #expect(windows.pressed.isEmpty)
    }

    @Test("Amount questions keep ties and refuse mixed units, partial evidence or a printed subtotal")
    func amountQuestions() {
        func read(_ values: [String], partial: Bool = false) -> DesktopReading {
            let lines = values.enumerated().map { n, value in
                DesktopReading.Fragment(text: value, frame: CGRect(x: 0, y: n * 40, width: 240, height: 22))
            }
            return DesktopReading(lines, image: false, partial: partial)
        }
        let items = ["Rail ticket £24.60", "Rail pass £12.45", "Museum £24.60"]
        let reading = read(items)
        #expect(reading.answer("How much did I spend on rail?").title == "£37.05 across 2 visible rows")
        #expect(reading.answer("What’s the total for rail?").rows.map(\.id) == [0, 1])
        #expect(reading.answer("Which is the largest expense?").rows.map(\.id) == [0, 2])
        #expect(reading.answer("Show the smallest amount").rows.map(\.id) == [1])
        #expect(reading.answer("Highest amount for rail").rows.map(\.id) == [0])
        for invalid in [
            read(items, partial: true),
            read(items + ["Tip $50"]),
            read(items + ["Subtotal £61.65"]),
            read(items + ["Total £61.65"]),
            read(items + ["Taxi EUR 28"]),
            read(["£ 2", "$ 3"])
        ] {
            for input in ["Total", "Lowest amount"] {
                #expect(invalid.answer(input).title.hasPrefix("Check the rows"))
            }
        }
        #expect(read(["Rail £ 2", "Air £ 3"]).answer("Total").title.hasPrefix("£5.00"))
        #expect(read(["Rail −£2.00", "Air £3.00"]).answer("Total").title.hasPrefix("£1.00"))
    }

    @Test("OCR on a rendered ticket locates the actual line on an offset screen")
    func ticket() async throws {
        let ticket = VStack(alignment: .leading, spacing: 36) {
            Text("Departure 10:42")
            Text("Arrival 12:35")
            Text("Coach B")
        }.font(.system(size: 32)).foregroundStyle(.black).padding(40).background(.white)
        let data = try hostPNG(of: ticket, in: .aqua)
        let bitmap = try #require(NSBitmapImageRep(data: data)?.cgImage)
        let frame = CGRect(x: -750, y: -140, width: 460, height: 330)
        #expect(await DesktopImageReader.recognize(bitmap, frame: frame, while: { false }) == nil)
        let reading = await DesktopImageReader.recognize(bitmap, frame: frame, lookingForPictures: true)
        let row = try #require(reading?.answer("Arrival").rows.first)
        #expect(row.text.contains("12:35"))
        #expect(frame.contains(row.box))
        #expect(abs(row.box.midY - frame.midY) < 50)
    }

    @Test("An answer stays bound to one visible row even if the model suggests unsupported text")
    func evidenceAnswer() async throws {
        let mac = try makeMac(model: FixedAnswer("Arrival 12:35"))
        mac.turnAsk(true)
        let doc = FakePart(
            role: "AXWindow",
            title: "Ticket",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [
                .text("Departure 10:42").placed(x: 10, y: 60), .text("Arrival 12:35").placed(x: 10, y: 122),
                .text("Coach B").placed(x: 10, y: 202)
            ]
        )
        windows.show([doc])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "When does the train arrive?"
        await desktop.find(on: mac)
        #expect(desktop.phase == .readConsent)
        await desktop.inspect(on: mac, image: false)
        guard case let .reading(result) = desktop.phase else {
            Issue.record("Expected a reading")
            return
        }
        #expect(result.answer(desktop.words).rows.map(\.text) == ["Arrival 12:35"])
        #expect(result.answer("Coach").rows.map(\.text) == ["Coach B"])
        #expect(await result.matching("When?", app: "Tickets", model: FixedAnswer("Arrival 13:25")) == nil)
        try requestImage(mac, name: "ticket", height: 332, expected: ["Arrival", "Read Aloud", "Stop"])
        #expect(windows.pressed.isEmpty)
    }

    @Test("Options retain privacy and accessibility choices and the panel renders in both appearances")
    func preferencePanel() async throws {
        let domain = "VetroDesktopTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let options = DesktopPreferences(defaults)
        #expect(options.listening == .conversation && !options.pointing && !options.advanced)
        options.pointing = true
        options.blocked["org.example"] = "Example"
        options.pointer = .glow
        options.speakReplies = true
        options.language = "fr-FR"
        options.listening = .hold
        let saved = DesktopPreferences(defaults)
        #expect(saved.speakReplies)
        #expect(saved.pointing && saved.pointer == .glow && saved.listening == .hold && !saved.permits("org.example"))
        guard let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let root = URL(filePath: folder, directoryHint: .isDirectory)
        let mac = try makeMac()
        mac.turnAsk(true)
        await saved.speech.language.check(saved.locale) { .missing($0.identifier(.bcp47)) }
        let view = DesktopPreferencesView(mac: mac, options: saved)
        for (style, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            try hostPNG(of: view, in: appearance).write(to: root.appending(path: "mac-preferences-\(style).png"))
        }
    }
}

extension DesktopAskTests {
    @Test("A missing control can be found by a separate one-time reading without losing the rest of the plan")
    func visualRecovery() async throws {
        #expect(DesktopReading.searchTerms("Click on the picture of a truck") == "truck")
        #expect(DesktopReading.searchTerms("Press the “Track parcel” button") == "Track parcel")
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        windows.show([FakePart(
            role: "AXWindow",
            frame: CGRect(x: 0, y: 0, width: 600, height: 400),
            parts: [.text("Track parcel").placed(x: 80, y: 100), .button("Preview").placed(x: 80, y: 175)]
        )])
        desktop.words = "Press the Track parcel button then Preview"
        await desktop.find(on: mac)
        try #require(desktop.canFindInWindow)
        await desktop.findInWindow(on: mac)
        try #require(desktop.phase == .readConsent)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        #expect(desktop.words == "Track parcel")
        await desktop.inspect(on: mac, image: false)
        guard case let .reading(reading) = desktop.phase else {
            Issue.record("Missing text")
            return
        }
        #expect(reading.answer(desktop.words).rows.first?.text == "Track parcel")
        #expect(desktop.remaining.first?.value == "Preview")
        try requestImage(mac, name: "visual", height: 365, expected: ["Track parcel", "Did This Step"])
        desktop.completedVisually(on: mac)
        try #require(desktop.phase == .ended(.done))
        try #require(desktop.remaining.first?.value == "Preview")
        await desktop.next(on: mac)
        guard case let .review(control, _, _) = desktop.phase else {
            Issue.record("Missing next step, got \(desktop.phase) in \(desktop.currentMode)")
            return
        }
        #expect(control.name == "Preview")
        #expect(windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("An optional thumbnail never reads field text and disappears on pause", arguments: [false, true])
    func thumbnail(hasField: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let box = CGRect(x: 0, y: 0, width: 600, height: 300)
        var items = [FakePart.button("Preview").placed(x: 40, y: 80)]
        if hasField {
            items.append(FakePart(role: "AXTextField", title: "Edit", text: "Private").placed(x: 40, y: 155))
        }
        windows.show([FakePart(role: "AXWindow", title: "Postcard", frame: box, parts: items)])
        desktop.words = "Preview"
        await desktop.find(on: mac)
        try #require(desktop.canShowPicture(on: mac))
        let sample = Label("Postcard", systemImage: "mountain.2.fill")
            .font(.largeTitle).foregroundStyle(.white).frame(width: 184, height: 108).background(.indigo.gradient)
        let data = try hostPNG(of: sample, in: .aqua)
        let image = try #require(NSBitmapImageRep(data: data)?.cgImage)
        await desktop.picture.take(on: mac) { frame, _, allowed in
            #expect(!hasField && frame == box && allowed())
            return image
        }
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        #expect(desktop.picture.failed == hasField)
        #expect((desktop.picture.image == nil) == hasField)
        if !hasField {
            try requestImage(mac, name: "thumbnail", height: 380, expected: ["Preview", "Stop"])
            desktop.pause(on: mac)
            #expect(desktop.isPaused && desktop.picture.image == nil)
        }
    }
}
