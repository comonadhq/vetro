import CoreProtocol
import Testing
@testable import AskEngine

@Suite("Typing by voice")
struct SpokenEntryTests {
    private static func reading(
        _ fields: [String], buttons: [String] = [], isComplete: Bool = true
    ) throws -> ScreenReading {
        let names = fields.map { ($0, AskTargetKind.field) } + buttons.map { ($0, .button) }
        return try ScreenReading(
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.sample"), name: "Sample"),
            controls: names.enumerated().map { ScreenControl(id: $0.offset, name: $0.element.0, kind: $0.element.1) },
            isComplete: isComplete
        )
    }

    struct Heard: Sendable {
        let words: String
        let fields: [String]
        let field: String
        let text: String

        init(_ words: String, _ fields: [String], _ field: String, _ text: String) {
            (self.words, self.fields, self.field, self.text) = (words, fields, field, text)
        }
    }

    @Test("Words with no quotes go into the field that the person named", arguments: [
        Heard("Type 3 in quantity.", ["Item Name", "Quantity"], "Quantity", "3"),
        Heard("Type station lunch into description.", ["Description"], "Description", "station lunch"),
        Heard("Type in the mountains in search shows.", ["Search", "Search Shows"], "Search Shows", "in the mountains"),
        Heard("Right gate 9 in location.", ["Location"], "Location", "gate 9"),
        Heard("Type Paris in search locations.", ["Search Locations"], "Search Locations", "Paris"),
        Heard("Enter Lyon and to destination", ["Destination", "From"], "Destination", "Lyon"),
        Heard("Set the quantity to 3.", ["Item Name", "Quantity"], "Quantity", "3"),
        Heard("Fill the Location field with Room 4", ["Location"], "Location", "Room 4"),
        Heard("Fill the quantity field with 3.", ["Quantity"], "Quantity", "3"),
        Heard("Feel the location field with Gate 9.", ["Location"], "Location", "Gate 9"),
        Heard(
            "Fill the search shows field within the mountains.",
            ["Search Shows"],
            "Search Shows",
            "in the mountains"
        ),
        Heard("Feel the search locations filled with Paris.", ["Search Locations"], "Search Locations", "Paris"),
        Heard("Fill the note field with Call Kim. Then post it.", ["Note"], "Note", "Call Kim. Then post it."),
        Heard("In the note field, write two litres", ["Note"], "Note", "two litres"),
        Heard("Put See you then in the message field", ["Message"], "Message", "See you then"),
        Heard("Schreibe Bis morgen in Nachricht", ["Nachricht"], "Nachricht", "Bis morgen"),
        Heard("escribe Hola en Mensaje", ["Mensaje"], "Mensaje", "Hola"),
        Heard("メモに牛乳と入力して", ["メモ"], "メモ", "牛乳"),
        Heard("在备注中输入牛奶", ["备注"], "备注", "牛奶")
    ])
    func exactField(_ heard: Heard) async throws {
        let model = FixedModel(["Item Name (text field)"])
        let screen = try Self.reading(heard.fields, buttons: ["Add Part"])
        let finding = await AskFinder(model: model).find(heard.words, in: screen)
        let field = try #require(screen.controls.first { $0.name == heard.field })
        #expect(finding == .step(field, .type(heard.text), .exactName))
        #expect(model.requests.withLock { $0.isEmpty })
    }

    @Test("The words stay as the person said them", arguments: [
        "Hello, Sam! Then call Kim and open Notes; thanks.", "no, not this", "delete everything then send it",
        "it costs £3.50 in cash", "please and thank you"
    ])
    func literal(_ text: String) throws {
        let entry = try #require(SpokenEntry("Type \(text) into the Message field"))
        #expect(entry.text(for: "Message") == text)
        #expect(SpokenEntry("Dictate “\(text)”")?.body == text)
    }

    @Test("A full stop that speech adds goes away only after a short value")
    func addedStop() {
        let fill = "Fill the note field with "
        #expect(SpokenEntry.withoutAddedStop(fill + "3.") == fill + "3")
        for text in ["Call Kim at the station today.", "Yes. No.", "Really?", "3"] {
            #expect(SpokenEntry.withoutAddedStop(fill + text) == fill + text)
        }
        #expect(SpokenEntry.withoutAddedStop("Open Notes.") == "Open Notes.")
        #expect(SpokenEntry("Enter text in the Search field") == nil)
    }

    @Test("An unknown field asks the person and never the model")
    func unknownField() async throws {
        let model = FixedModel(["Item Name (text field)"])
        let screen = try Self.reading(["Item Name", "Notes"], buttons: ["Add Part"])
        let finding = await AskFinder(model: model).find("Type 3 in the amount", in: screen)
        #expect(finding == .choose(Array(screen.controls.prefix(2)), .exactName))
        #expect(model.requests.withLock { $0.isEmpty })
        let answer = AskFinder(model: nil).finish(
            "Type 3 in the amount",
            with: screen.controls[1],
            method: .exactName,
            in: screen
        )
        #expect(answer == .needsText(screen.controls[1], .exactName))
        #expect(SpokenEntry("Type 3 in the amount")?.likelyText == "3")
    }

    @Test("Two fields with one name, and a window that was read in part, need a choice")
    func unclearField() async throws {
        let twice = try Self.reading(["Name", "Name"])
        #expect(await AskFinder(model: nil).find("type Kim in name", in: twice) == .choose(twice.controls, .exactName))
        let part = try Self.reading(["Name"], isComplete: false)
        #expect(await AskFinder(model: nil).find("type Kim in name", in: part) == .choose(part.controls, .exactName))
    }

    @Test("A control with a typing word in its name keeps its meaning", arguments: [
        ("Enter Full Screen", "Enter Full Screen"), ("add part", "Add Part"), ("Write Review", "Write Review")
    ])
    func names(_ words: String, _ name: String) async throws {
        let screen = try Self.reading(["Item Name"], buttons: ["Enter Full Screen", "Add Part", "Write Review"])
        let target = try #require(screen.controls.first { $0.name == name })
        let finding = await AskFinder(model: nil).find(words, in: screen)
        #expect(finding == .step(target, .press, .exactName) || finding == .finger(target, .exactName))
    }

    @Test("Other requests are not typing", arguments: [
        "put this window on the left", "set a timer", "add 2 and 2", "turn on captions", "right", "type"
    ])
    func otherRequests(_ words: String) {
        #expect(SpokenEntry(words)?.isDefinite != true)
    }

    @Test("A halt never proposes to start something", arguments: [
        ("Stop the episode.", "Pause"), ("pause this song", "Pause"), ("halt the podcast", "Pause"), (
            "stop playing",
            nil
        ),
        ("Stop the recording thing", nil), ("end the show", "Pause")
    ] as [(String, String?)])
    func halting(_ words: String, _ name: String?) async throws {
        let model = FixedModel(["Play (button)"])
        let all = try Self.reading([], buttons: ["Play", "Pause", "Start Recording", "Resume"])
        let target = all.controls.first { $0.name == name }
        let finding = await AskFinder(model: model).find(words, in: all)
        if let target {
            #expect(finding == .step(target, .press, .exactName))
        } else {
            #expect(finding == .nothing || finding == .unclear)
        }
        let playOnly = try Self.reading([], buttons: ["Play", "Start Recording"])
        let other = await AskFinder(model: model).find(words, in: playOnly)
        #expect(other == .nothing || other == .unclear)
    }

    @Test("A halt turns a switch off and never on")
    func haltingSwitch() async throws {
        let screen = try ScreenReading(
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.sample"), name: "Sample"),
            controls: [ScreenControl(id: 0, name: "Live Updates", kind: .onOffSwitch, isOn: false)]
        )
        let model = FixedModel(["Live Updates (switch)"])
        let finding = await AskFinder(model: model).find("stop the updates that come live", in: screen)
        #expect(finding == .alreadySet(screen.controls[0]))
    }

    @Test("A name that speech changed a little is offered and never pressed at once", arguments: [
        ("Click include tags", "Include Tax"), ("Select Favorites.", "Favourites")
    ])
    func nearName(_ words: String, _ name: String) async throws {
        let screen = try Self.reading([], buttons: ["Include Tax", "Favourites", "Show Grid", "Add Card"])
        let target = try #require(screen.controls.first { $0.name == name })
        #expect(await AskFinder(model: nil).find(words, in: screen) == .choose([target], .exactName))
    }

    @Test("A small word inside a name does not hide it, and a short name needs all its letters")
    func smallWords() async throws {
        let screen = try Self.reading([], buttons: ["Attach Receipt", "Next", "Text"])
        let target = screen.controls[0]
        #expect(await AskFinder(model: nil).find("Click Attach a receipt.", in: screen) == .finger(target, .exactName))
        #expect(await AskFinder(model: nil).find("click nexd", in: screen) == .nothing)
    }
}
