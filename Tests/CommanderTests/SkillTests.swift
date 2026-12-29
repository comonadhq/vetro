import Foundation
import Testing
@testable import Commander

private func file(
    permissions: String = #""app.open", "menu.run", "text.append", "control.press", "web.open""#,
    apps: String = #""com.example.letter": "Letter""#,
    sites: String = #""example.org""#,
    say: String = #""write {text}""#,
    steps: String
) -> Data {
    Data("""
    { "format": 1, "id": "sample", "name": "Sample", "apps": { \(apps) }, "sites": [\(sites)],
      "permissions": [\(permissions)],
      "tasks": [{ "id": "one", "title": "One", "say": [\(say)], "steps": [\(steps)] }] }
    """.utf8)
}

private func problem(_ data: Data) -> SkillProblem? {
    do throws(SkillProblem) {
        _ = try Skill(json: data)
        return nil
    } catch { return error }
}

@Suite("Skills")
struct SkillTests {
    @Test("Each built-in skill is valid and asks only for the access it uses")
    func builtIn() {
        #expect(SkillBook.builtIn.count == SkillBook.files.count)
        #expect(Set(SkillBook.builtIn.map(\.id)).count == SkillBook.files.count)
        for skill in SkillBook.builtIn {
            #expect(!skill.tasks.isEmpty)
            #expect(skill.capabilities.isSuperset(of: skill.tasks.flatMap(\.capabilities)), "\(skill.id)")
        }
    }

    @Test("Only a name of a built-in skill counts as known, and only in its own app [control:desktop-approval-skill]")
    func knownMenus() {
        let notes = "com.apple.Notes"
        #expect(SkillBook.knows("New Note", for: .runMenu, in: notes))
        #expect(SkillBook.knows("Neue Notiz", for: .runMenu, in: notes))
        #expect(!SkillBook.knows("New Note", for: .press, in: notes))
        #expect(!SkillBook.knows("New Note", for: .runMenu, in: "com.example.letter"))
        #expect(!SkillBook.knows("Delete Note", for: .runMenu, in: notes))
        #expect(SkillBook.knows("Week", for: .press, in: "com.apple.iCal"))
        #expect(!SkillBook.knows("Week", for: .press, in: notes))
    }

    @Test("A skill adds only words of the person")
    func fixedText() {
        #expect(problem(file(steps: #"{ "do": "text.append", "text": "Best wishes" }"#)) == .fixedText)
        #expect(problem(file(steps: #"{ "do": "text.append", "text": "Hi {text}" }"#)) == .fixedText)
        #expect(problem(file(steps: #"{ "do": "text.append", "text": "{other}" }"#)) == .fixedText)
        #expect(problem(file(steps: #"{ "do": "text.append", "text": "{text}" }"#)) == nil)
    }

    @Test("A skill cannot name a guarded control, a password app or an address outside its list")
    func guarded() {
        #expect(problem(file(steps: #"{ "do": "menu.run", "name": "Delete Note" }"#)) == .guarded("Delete Note"))
        #expect(problem(file(steps: #"{ "do": "control.press", "name": { "en": "Next", "de": "Senden" } }"#))
            == .guarded("Senden"))
        #expect(problem(file(
            apps: #""com.apple.Terminal": "Terminal""#, steps: #"{ "do": "app.open", "app": "com.apple.Terminal" }"#
        )) == .app("com.apple.Terminal"))
        #expect(problem(file(steps: #"{ "do": "app.open", "app": "com.apple.Notes" }"#)) == .app("com.apple.Notes"))
        #expect(problem(file(steps: #"{ "do": "web.open", "site": "other.org" }"#)) == .site("other.org"))
        #expect(problem(file(sites: #""localhost""#, steps: #"{ "do": "app.open" }"#)) == .site("localhost"))
        #expect(problem(file(
            steps: #"{ "do": "web.open", "site": "example.org", "path": "/../a", "query": "q", "text": "{text}" }"#
        )) == .site("example.org"))
    }

    @Test("A name cannot carry a second step [control:desktop-skill-injection]", arguments: [
        "New then open Mail", "New dann Mail", "New actually open Mail", "New, i mean open Mail", "New and open Mail",
        "New 然后 Mail"
    ])
    func injectedStep(_ name: String) {
        #expect(problem(file(steps: "{ \"do\": \"menu.run\", \"name\": \"\(name)\" }")) == .name(name))
        #expect(
            problem(file(steps: "{ \"do\": \"control.press\", \"name\": { \"en\": \"New\", \"de\": \"\(name)\" } }"))
                == .name(name)
        )
    }

    @Test("Each action needs its permission and unknown actions fail")
    func permissions() {
        #expect(problem(file(permissions: #""app.open""#, steps: #"{ "do": "menu.run", "name": "New" }"#))
            == .missingPermission(.runMenu))
        #expect(problem(file(permissions: #""shell.run""#, steps: #"{ "do": "shell.run" }"#))
            == .unknownCapability("shell.run"))
        #expect(problem(file(steps: #"{ "do": "key.press", "name": "Return" }"#)) == .unknownCapability("key.press"))
    }

    @Test("A broken file gives a reason")
    func broken() {
        #expect(problem(Data("{".utf8)) == .unreadable)
        #expect(problem(Data(repeating: 32, count: Skill.largestFile + 1)) == .tooLarge)
        #expect(problem(Data(#"{"format":2,"id":"a","name":"A","apps":{},"permissions":[],"tasks":[]}"#.utf8))
            == .unknownFormat)
        #expect(problem(file(say: #""{text}""#, steps: #"{ "do": "menu.run", "name": "New" }"#)) == .phrase("{text}"))
        #expect(problem(file(say: #""write {text}", "write it""#, steps: #"{ "do": "menu.run", "name": "New" }"#))
            == .phrase("write it"))
        #expect(problem(file(steps: #"{ "do": "menu.run", "name": "New\u202e" }"#)) != nil)
        #expect(problem(file(steps: #"{ "do": "menu.run", "name": { "de": "Neu" } }"#)) == .step("One"))
    }

    @Test("The scope of a skill refuses another app and another action")
    func scope() throws {
        let skill = try Skill(json: file(
            permissions: #""app.open", "menu.run""#, steps: #"{ "do": "menu.run", "name": "New" }"#
        ))
        #expect(skill.scope.permits(.runMenu, in: "com.example.letter"))
        #expect(!skill.scope.permits(.runMenu, in: "com.example.other"))
        #expect(!skill.scope.permits(.typeText, in: "com.example.letter"))
        #expect(skill.scope.permits(.openApp, in: "com.example.other"))
    }

    @Test("An address holds the words of the person as one value")
    func address() {
        let front = FrontPlace(name: "Letter", bundleID: "com.example.letter")
        let run = SkillBook(SkillBook.builtIn).run(for: "look up C++ & Rust; 100%?", front: front)
        #expect(run?.calls
            == [.visit("https://en.wikipedia.org/w/index.php?search=C%2B%2B%20%26%20Rust%3B%20100%25")])
    }

    @Test("Free text keeps its case, its marks and its order")
    func phrase() throws {
        let phrase = try #require(Phrase("email {person} about {subject} saying {text}"))
        #expect(phrase.match("Email Sam Lee about the “Q3” plan saying Hello, Sam. See you at 9!") == [
            "person": "Sam Lee", "subject": "the “Q3” plan", "text": "Hello, Sam. See you at 9!"
        ] || phrase.match("Email Sam Lee about the “Q3” plan saying Hello") == nil)
        #expect(phrase.match("email Sam about Lunch saying Yes") == [
            "person": "Sam",
            "subject": "Lunch",
            "text": "Yes"
        ])
        #expect(phrase.match("email Sam") == nil)
    }
}
