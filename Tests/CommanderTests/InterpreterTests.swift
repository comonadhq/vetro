import Testing
@testable import Commander

private let apps = AppNames(["Notes", "Calendar", "Safari", "TextEdit", "Mail", "Finder"], browser: "Safari")
private let letter = FrontPlace(name: "Letter", bundleID: "com.example.letter")

private func split(_ words: String) -> [String]? {
    words.replacing(/[ ]and (?=put|center|open|scroll|type|undo)/.ignoresCase(), with: ";")
        .replacing(", then ", with: ";").replacing(" then ", with: ";").split(separator: ";").map(String.init)
}

private func read(
    _ words: String,
    front: FrontPlace = letter,
    languages: [String] = ["en"]
) -> Interpreter.Reading {
    Interpreter(apps: apps, skills: SkillBook(SkillBook.builtIn, languages: languages))
        .read(words, after: Conversation.Subject(), front: front, split: split)
}

private func words(_ reading: Interpreter.Reading) -> [String]? {
    if case let .words(words, _) = reading { words } else { nil }
}

@Suite("Reading a spoken request")
struct InterpreterTests {
    @Test("A pronoun inside one sentence follows the earlier part")
    func oneSentence() {
        #expect(words(read("open notes and put it on the left")) == ["open notes", "Tile window left"])
        #expect(words(read("Open Notes and put it on the left then open Calendar and put it on the right"))
            == ["Open Notes", "Tile window left", "open Calendar", "Tile window right"])
    }

    @Test("A named step moves “it” to the app in front [control:desktop-talk-front]", arguments: [
        ("click Refresh then click it", ["click Refresh", "Click Refresh"]),
        ("put this window on the left then center it", [WindowSpot(.left).words, WindowSpot(.center).words]),
        ("scroll down then center it", ["Scroll down", WindowSpot(.center).words]),
        ("open Mail then switch back", ["open Mail", "Launch “Safari”"]),
        ("click it then switch back", ["Launch “Notes”", "Click Preview", "Launch “Safari”"]),
        ("click it then click Refresh then click it", [
            "Launch “Notes”", "Click Preview", "click Refresh", "Click Refresh"
        ])
    ])
    func afterSwitchByHand(said: String, expected: [String]) {
        var talk = Conversation()
        talk.hear("click Preview", as: nil, in: "Notes", at: .now)
        talk.finish(.press("Preview"))
        let reading = Interpreter(apps: apps, skills: SkillBook([])).read(
            said, after: talk.subject, front: FrontPlace(name: "Safari", bundleID: "com.apple.Safari"), split: split
        )
        #expect(words(reading) == expected, "\(reading)")
    }

    @Test("A misheard app name becomes the one app that it can mean")
    func misheard() {
        #expect(words(read("open calender")) == ["open “Calendar”"])
        #expect(words(read("open text edit")) == ["open “TextEdit”"])
        #expect(words(read("open my browser")) == ["open “Safari”"])
        #expect(words(read("open the sidebar")) == ["open the sidebar"])
    }

    @Test("A phrase of a skill becomes its steps in the language of the Mac")
    func skill() {
        #expect(words(read("Note down Buy oat milk, then call Kim."))
            == ["Launch “Notes”", "Menu New Note", "Type “Buy oat milk, then call Kim”"])
        #expect(words(read("note down Milch kaufen", languages: ["de-DE", "en"]))
            == ["Launch “Notes”", "Menu Neue Notiz", "Type “Milch kaufen”"])
        let notes = FrontPlace(name: "Notes", bundleID: "com.apple.Notes")
        #expect(words(read("note down Tea", front: notes)) == ["Menu New Note", "Type “Tea”"])
    }

    @Test("The words after a skill phrase stay whole")
    func skillText() {
        #expect(words(read("note down call Kim please"))?.last == "Type “call Kim please”")
        #expect(words(read("note down use tea instead"))?.last == "Type “use tea instead”")
    }

    @Test("A skill for one app stays out of the others")
    func scopedSkill() {
        #expect(words(read("next picture")) == ["next picture"])
        let preview = FrontPlace(name: "Preview", bundleID: "com.apple.Preview")
        #expect(words(read("next picture", front: preview)) == ["Menu Next Item"])
    }

    @Test("An opening word goes away only before a request", arguments: [
        ("Okay, now open notes", "open notes"), ("Now Playing", "Now Playing"), ("thanks, scroll down", "Scroll down"),
        ("Next Page", "Next Page"), ("Great Britain", "Great Britain"), ("could you scroll up please", "Scroll up"),
        ("Open Notes.", "Open Notes"), ("Next Page!", "Next Page"), ("Put this window on the left.", "Tile window left")
    ])
    func opening(_ said: String, _ request: String) {
        #expect(words(read(said)) == [request])
    }

    @Test("A question goes back to the person")
    func question() {
        #expect(read("click it") == .unclear(.whichControl))
        #expect(read("open notes and undo that") != .restore)
    }

    @Test("An app name matches only one app", arguments: [
        ("calender", "Calendar"), ("the Notes app", "Notes"), ("text edit", "TextEdit"), ("browser", "Safari"),
        ("note", nil), ("cal", nil), ("sidebar", nil), ("", nil)
    ] as [(String, String?)])
    func appNames(_ said: String, _ name: String?) {
        #expect(apps.match(said) == name)
    }

    @Test("A longer app name hides the shorter one inside it")
    func mentioned() {
        let names = AppNames(["Safari", "Safari Technology Preview", "Preview", "Notes"])
        #expect(names.mentioned(in: "put notes next to safari technology preview")
            == ["Notes", "Safari Technology Preview"])
    }

    @Test("Quiet audio ends a phrase only when its words are steady")
    func quiet() {
        let complete = SpeechPause.complete
        #expect(!complete.isOver(audio: .milliseconds(359), text: .milliseconds(200)))
        #expect(!complete.isOver(audio: .milliseconds(600), text: .milliseconds(100)))
        #expect(complete.isOver(audio: .milliseconds(360), text: .milliseconds(120)))
        #expect(complete.isOver(audio: nil, text: .milliseconds(360)))
        #expect(!SpeechPause.unfinished.isOver(audio: .seconds(2), text: .milliseconds(1900)))
    }

    @Test("A spoken place selects one of the choices", arguments: [
        ("the second one", 1), ("number three", 2), ("the last one", 2), ("choose the first", 0), ("option 2", 1),
        ("fourth", nil), ("Next Page", nil), ("option 0", nil)
    ] as [(String, Int?)])
    func places(_ said: String, _ index: Int?) {
        #expect(SpokenPlace.index(in: said, of: 3) == index)
        #expect(SpokenPlace.index(in: said, of: 1) == nil)
    }

    @Test("A complete command needs a short pause and free text needs a long one", arguments: [
        ("open notes", SpeechPause.complete), ("open notes and", .unfinished), ("open", .unfinished),
        ("note down buy milk", .open), ("something else", .open), ("", .unfinished), ("put it on the", .unfinished), (
            "No,",
            .unfinished
        ),
        ("wait", .unfinished), ("Hey Vetro", .unfinished)
    ])
    func pause(_ spoken: String, _ pause: SpeechPause) {
        #expect(SpeechPause(after: spoken) { $0 == "open notes" } == pause)
    }
}
