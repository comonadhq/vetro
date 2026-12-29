import AskEngine
import Commander
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Skills on this Mac", .serialized)
struct DesktopSkillTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "vetro-skills-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let sample = Data("""
    { "format": 1, "id": "letters", "name": "Letters", "apps": { "com.example.letter": "Letter" },
      "permissions": ["control.press", "text.append"],
      "tasks": [
        { "id": "look", "title": "Look at the letter", "say": ["look at my letter"],
          "steps": [{ "do": "control.press", "name": "Preview" }] },
        { "id": "find", "title": "Find words", "say": ["hunt for {text}"],
          "steps": [{ "do": "text.append", "text": "{text}", "field": "Search" }] }
      ] }
    """.utf8)

    private func withStore(_ body: @MainActor (UserDefaults, URL) async throws -> Void) async throws {
        let name = "vetro-skills-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        try await body(defaults, folder)
    }

    @Test("A skill works only after the person adds it, and a changed file stops it [control:desktop-skill-digest]")
    func digest() async throws {
        try await withStore { defaults, folder in
            let store = DesktopSkills(defaults, folder: folder)
            let front = FrontPlace(name: "Letter", bundleID: "com.example.letter")
            #expect(store.book.run(for: "look at my letter", front: front) == nil)
            try store.add(Skill(json: sample), from: sample)
            #expect(store.failure == nil)
            #expect(store.book.run(for: "look at my letter", front: front)?.calls == [.press("Preview")])
            let again = DesktopSkills(defaults, folder: folder)
            #expect(again.added.map(\.id) == ["letters"] && again.changed.isEmpty)
            let file = folder.appending(path: "letters.json")
            let text = try String(contentsOf: file, encoding: .utf8)
            try Data(text.replacingOccurrences(of: "Preview", with: "Archive").utf8).write(to: file)
            let changed = DesktopSkills(defaults, folder: folder)
            #expect(changed.added.isEmpty && changed.changed == ["letters"])
            #expect(changed.book.run(for: "look at my letter", front: front) == nil)
            changed.remove("letters")
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(DesktopSkills(defaults, folder: folder).changed.isEmpty)
        }
    }

    @Test("A file in the folder that nobody added does nothing")
    func strangeFile() async throws {
        try await withStore { defaults, folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try sample.write(to: folder.appending(path: "letters.json"))
            let store = DesktopSkills(defaults, folder: folder)
            #expect(store.added.isEmpty && store.changed.isEmpty)
        }
    }

    @Test("A skill that is off stays off, and a built-in ID is taken")
    func switches() async throws {
        try await withStore { defaults, folder in
            let store = DesktopSkills(defaults, folder: folder)
            let notes = try #require(SkillBook.builtIn.first { $0.id == "notes" })
            store.turn(notes, on: false)
            #expect(!DesktopSkills(defaults, folder: folder).isOn(notes))
            let front = FrontPlace(name: "Letter", bundleID: "com.example.letter")
            #expect(store.book.run(for: "note down tea", front: front) == nil)
            let text = try #require(String(bytes: sample, encoding: .utf8))
            let copy = Data(text.replacing("\"letters\"", with: "\"notes\"").utf8)
            try store.add(Skill(json: copy), from: copy)
            #expect(store.failure != nil && store.added.isEmpty)
        }
    }
}

private struct FixedPlanner: DesktopPlanner {
    let state = AskModelState.ready
    let answer: [String]

    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? { nil }
    func steps(for _: String, options _: [String]) async throws -> [String] { answer }
}

extension DesktopAskTests {
    private static let notes = OpenAppProcess(
        processID: 71,
        launchDate: .distantPast,
        name: "Notes",
        bundleID: "com.apple.Notes",
        bundlePath: "/System/Applications/Notes.app"
    )

    private var withNotes: DesktopApplications {
        DesktopApplications(running: { [Self.notes] }, activate: { _, _ in false }, isFrontmost: { _ in true })
    }

    @Test("A skill gives its steps one at a time and each one waits for approval [control:desktop-skill-steps]")
    func skillSteps() async throws {
        let mac = try makeMac(applications: withNotes)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "Note down call Kim then open the door.", on: mac)
        guard case let .bringForward(app) = desktop.phase else {
            Issue.record("Expected a review of the app switch, found \(desktop.phase)")
            return
        }
        #expect(app.name == "Notes")
        #expect(desktop.remaining.map(\.value) == ["Menu New Note", "Type “call Kim then open the door”"])
        #expect(desktop.talk.skill?.skill == "Notes")
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed }.isEmpty)
    }

    @Test("A step of a skill does not run in an app outside its list [control:desktop-skill-scope]")
    func skillScope() async throws {
        let mac = try makeMac(applications: withNotes)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "note down tea", on: mac)
        #expect(desktop.scopeRefuses(.typeText, in: "com.example.letter"))
        #expect(!desktop.scopeRefuses(.typeText, in: "com.apple.Notes"))
        #expect(desktop.scopeRefuses(.press, in: "com.apple.Notes"))
        let text = try #require(desktop.remaining.last?.value)
        desktop.request?.stop.set()
        desktop.remaining = []
        await desktop.start(text, on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(windows.state.withLock { $0.typed }.isEmpty)
    }

    @Test("A plan of the model shows its steps and starts none [control:desktop-commander-review]")
    func modelPlan() async throws {
        let answer = ["Put Notes on the right half"]
        let mac = try makeMac(model: FixedPlanner(answer: answer), applications: withNotes)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "my notes belong over there at the right, I think", on: mac)
        guard case let .suggestion(route) = desktop.phase else {
            Issue.record("Expected a plan, found \(desktop.phase)")
            return
        }
        #expect(route.steps == ["Launch “Notes”", "Tile window right"])
        #expect(!desktop.awaitsApproval)
        #expect(windows.pressed.isEmpty)
        await desktop.prepareSuggestion(on: mac, edit: false)
        guard case .bringForward = desktop.phase else {
            Issue.record("Expected the first review, found \(desktop.phase)")
            return
        }
        #expect(desktop.remaining.map(\.value) == ["Tile window right"])
    }

    @Test("A plan with an app that the person did not name is refused")
    func modelPlanIsGrounded() async throws {
        let mac = try makeMac(model: FixedPlanner(answer: ["Open Mail"]), applications: withNotes)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "my notes belong over there at the right, I think", on: mac)
        if case .suggestion = desktop.phase { Issue.record("An invented step became a plan") }
        #expect(windows.pressed.isEmpty)
    }
}
