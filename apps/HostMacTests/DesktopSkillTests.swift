import AskEngine
import Commander
import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Skills on this Mac", .serialized)
struct DesktopSkillTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "vetro-skills-\(UUID().uuidString)", directoryHint: .isDirectory)
    let sample = Data("""
    { "format": 1, "id": "letters", "name": "Letters", "apps": { "com.example.letter": "Letter" },
      "permissions": ["control.press", "text.append"],
      "tasks": [
        { "id": "look", "title": "Look at the letter", "say": ["look at my letter"],
          "steps": [{ "do": "control.press", "name": "Preview" }] },
        { "id": "find", "title": "Find words", "say": ["hunt for {text}"],
          "steps": [{ "do": "text.append", "text": "{text}", "field": "Search" }] }
      ] }
    """.utf8)

    func withStore(_ body: @MainActor (UserDefaults, URL) async throws -> Void) async throws {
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

    @Test("Each step of a built-in skill stays one step, and a wrong app name is refused")
    func wholeSteps() async throws {
        #expect(SkillBook.builtIn.allSatisfy(DesktopSkills.keepsItsSteps))
        #expect(SkillBook.builtIn.flatMap(\.apps).allSatisfy { !SkillAppName($0).isWrong })
        let text = try #require(String(bytes: sample, encoding: .utf8))
        let renamed = Data(text.replacing("com.example.letter", with: "com.apple.mail").utf8)
        try await withStore { defaults, folder in
            let store = DesktopSkills(defaults, folder: folder)
            try store.add(Skill(json: renamed), from: renamed)
            #expect(store.added.isEmpty && store.failure?.contains("different app") == true)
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

struct FixedPlanner: DesktopPlanner {
    let state = AskModelState.ready
    let answer: [String]
    var control: String?
    var route: String?

    func pick(from names: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? {
        names.first { name in control.map(name.hasPrefix) == true }
    }

    func select(
        _ purpose: AskSelection, from names: [String], for request: String, in app: String
    ) async throws(AskModelFailure) -> String? {
        guard purpose == .plan else { return try await pick(from: names, for: request, in: app) }
        return names.first { $0 == route }
    }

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

    var withNotes: DesktopApplications {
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
        #expect(desktop.talk.planned.compactMap(\.scope).count == 3)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed }.isEmpty)
    }

    @Test("A step of a skill does not run in an app outside its list [control:desktop-skill-scope]")
    func skillScope() async throws {
        let mac = try makeMac(applications: withNotes)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "note down tea", on: mac)
        #expect(desktop.currentScope?.permits(.typeText, in: "com.example.letter") == false)
        #expect(desktop.currentScope?.permits(.typeText, in: "com.apple.Notes") == true)
        #expect(desktop.currentScope?.permits(.press, in: "com.apple.Notes") == false)
        let text = try #require(desktop.remaining.last?.value)
        desktop.request?.stop.set()
        desktop.remaining = []
        await desktop.start(text, on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(windows.state.withLock { $0.typed }.isEmpty)
    }

    @Test("A skill step that a model planned keeps the limits of its skill [control:desktop-skill-plan-scope]")
    func plannedSkillScope() async throws {
        let model = FixedPlanner(answer: ["Notes: Start an empty note"])
        let mac = try makeMac(model: model, applications: withNotes)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "my notes should begin with something fresh", on: mac)
        guard case .suggestion = desktop.phase else {
            Issue.record("Expected a plan, found \(desktop.phase)")
            return
        }
        await desktop.prepareSuggestion(on: mac, edit: false)
        let step = try #require(desktop.remaining.last?.value)
        #expect(step == "Menu New Note")
        desktop.request?.stop.set()
        desktop.remaining = []
        await desktop.start(step, on: mac)
        #expect(desktop.phase == .ended(.changed))
    }

    @Test("A correction of one step keeps the limits of the later skill steps")
    func correctedSkillScope() async throws {
        let mac = try makeMac(applications: withNotes)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "note down tea", on: mac)
        await desktop.take(utterance: "no, scroll down", on: mac)
        #expect(desktop.talk.planned.map { $0.scope == nil } == [true, false, false])
        desktop.request?.stop.set()
        desktop.remaining = []
        await desktop.start("Type “tea”", on: mac)
        #expect(desktop.phase == .ended(.changed))
        #expect(windows.state.withLock { $0.typed }.isEmpty)
    }

    @Test("A skill opens an app only when its identifier is on the list [control:desktop-skill-app]")
    func mislabelledApp() async throws {
        let file = Data("""
        { "format": 1, "id": "sample", "name": "Sample", "apps": { "com.example.other": "Notes" },
          "permissions": ["app.open"],
          "tasks": [{ "id": "one", "title": "One", "say": ["begin my sample"],
            "steps": [{ "do": "app.open", "app": "com.example.other" }] }] }
        """.utf8)
        let mac = try makeMac(applications: withNotes)
        try await withSkill(file, on: mac) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            #expect(desktop.phase == .ended(.changed), "\(desktop.phase)")
            #expect(!desktop.awaitsApproval)
        }
    }

    private func withSkill(
        _ file: Data,
        on mac: HostSessionController,
        model: (any AskModel)? = nil,
        _ body: @MainActor (DesktopAsk) async throws -> Void
    ) async throws {
        let name = "vetro-skills-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let folder = FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        mac.ask = HostAskState(services: HostAskServices(
            settings: HostAskSettings(), model: model, defaults: defaults, applications: withNotes, skillFolder: folder
        ))
        mac.turnAsk(true)
        try mac.ask.services.skills.add(Skill(json: file), from: file)
        defer { mac.ask.services.desktop.reset() }
        try await body(mac.ask.services.desktop)
    }

    private func oneStep(_ action: String, _ name: String, permissions: [String]? = nil) -> Data {
        let list = (permissions ?? [action]).map { "\"\($0)\"" }.joined(separator: ", ")
        return Data("""
        { "format": 1, "id": "sample", "name": "Sample", "apps": { "com.example.letter": "Letter" },
          "permissions": [\(list)],
          "tasks": [{ "id": "one", "title": "One", "say": ["begin my sample"],
            "steps": [{ "do": "\(action)", "name": "\(name)" }] }] }
        """.utf8)
    }

    @Test(
        "A model never offers a different control or route for a skill step [control:desktop-skill-exact]",
        arguments: [
            "Preview", nil
        ]
    )
    func exactSkillName(control: String?) async throws {
        let mac = try makeMac()
        let model = FixedPlanner(answer: ["Scroll down"], control: control, route: "Scroll down")
        try await withSkill(oneStep("control.press", "Quiet Layout"), on: mac, model: model) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            #expect(desktop.phase == .ended(.nothingFound), "\(desktop.phase)")
        }
    }

    @Test("A skill step never offers a name that is only near [control:desktop-skill-near]", arguments: [
        "Previews", "Pre view"
    ])
    func nearSkillName(name: String) async throws {
        let mac = try makeMac()
        try await withSkill(oneStep("control.press", name), on: mac) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            #expect(desktop.phase == .ended(.nothingFound), "\(desktop.phase)")
        }
    }

    @Test("A skill step never offers a field that its file does not name [control:desktop-skill-field]")
    func missingSkillField() async throws {
        let mac = try makeMac()
        let file = Data("""
        { "format": 1, "id": "sample", "name": "Sample", "apps": { "com.example.letter": "Letter" },
          "permissions": ["text.append"],
          "tasks": [{ "id": "one", "title": "One", "say": ["remember {text}"],
            "steps": [{ "do": "text.append", "text": "{text}", "field": "Diary" }] }] }
        """.utf8)
        try await withSkill(file, on: mac) { desktop in
            await desktop.take(utterance: "remember the milk", on: mac)
            #expect(desktop.phase == .ended(.nothingFound), "\(desktop.phase)")
        }
    }

    @Test("Pointing cannot turn into a read without that permission [control:desktop-skill-limits]", arguments: [
        false, true
    ])
    func locateStaysLocate(mayRead: Bool) async throws {
        let mac = try makeMac()
        let permissions = ["window.locate"] + (mayRead ? ["window.read"] : [])
        let file = oneStep("window.locate", "Red Circle", permissions: permissions)
        try await withSkill(file, on: mac) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            #expect(desktop.phase == (mayRead ? .readConsent : .ended(.changed)), "\(desktop.phase)")
            #expect((desktop.talk.notice == nil) == mayRead)
        }
    }

    @Test("An approval outside the permissions does nothing [control:desktop-skill-gate]", arguments: [false, true])
    func approvalGate(isVisual: Bool) async throws {
        let mac = try makeMac()
        let pointing = try Skill(json: oneStep("window.locate", "Preview")).scope
        try await withSkill(oneStep("control.press", "Preview"), on: mac) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            guard case let .review(control, _, method) = desktop.phase else {
                Issue.record("Expected a review of Preview, found \(desktop.phase)")
                return
            }
            desktop.talk.planned = desktop.talk.planned.map { step in
                var step = step
                step.scope = pointing
                return step
            }
            desktop.request?.visualSearch = isVisual
            desktop.phase = .review(control, .press, method)
            await desktop.approve(on: mac)
            #expect(windows.pressed.isEmpty)
            #expect(desktop.phase == .ended(.changed) && desktop.talk.notice != nil, "\(desktop.phase)")
        }
    }

    @Test("Vetro offers a scroll or a read after a missed step only when the skill has it", arguments: [
        [], ["window.read"], ["window.scroll"]
    ])
    func offers(extra: [String]) async throws {
        let mac = try makeMac()
        let file = oneStep("control.press", "Quiet Layout", permissions: ["control.press"] + extra)
        try await withSkill(file, on: mac) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            #expect(desktop.phase == .ended(.nothingFound) && desktop.canEdit)
            #expect(desktop.canFindInWindow == extra.contains("window.read"))
            #expect(desktop.canLookFurther == extra.contains("window.scroll"))
        }
    }

    @Test("A step that the person leaves as it is keeps its limits after an edit [control:desktop-skill-edit]")
    func editedSkill() async throws {
        let mac = try makeMac()
        try await withSkill(oneStep("control.press", "Preview"), on: mac) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            desktop.revise(on: mac)
            #expect(desktop.words == "Click Preview")
            desktop.words += "; Scroll down"
            await desktop.find(on: mac)
            #expect(desktop.talk.planned.map { $0.scope != nil } == [true, false], "\(desktop.talk.planned)")
            desktop.reset()
            desktop.words = "Click Preview"
            await desktop.find(on: mac)
            #expect(desktop.talk.planned.isEmpty)
        }
    }

    @Test("An edit of a file step keeps the limits of the later skill steps [control:desktop-skill-files]")
    func editedFiles() async throws {
        let file = Data("""
        { "format": 1, "id": "sample", "name": "Sample", "apps": { "com.example.letter": "Letter" },
          "permissions": ["control.press"],
          "tasks": [{ "id": "one", "title": "One", "say": ["begin my sample"],
            "steps": [{ "do": "control.press", "name": "Preview" }, { "do": "control.press", "name": "Next Page" }] }] }
        """.utf8)
        let mac = try makeMac()
        try await withSkill(file, on: mac) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            await desktop.take(utterance: "no, move Q3 receipts into a folder called Finance", on: mac)
            try #require(desktop.phase == .files, "\(desktop.phase)")
            desktop.reviseFiles(on: mac)
            #expect(desktop.words.hasSuffix("; Click Next Page"), "\(desktop.words)")
            await desktop.find(on: mac)
            #expect(desktop.talk.planned.map { $0.scope != nil } == [false, true], "\(desktop.talk.planned)")
        }
    }

    @Test("A suggested plan that the person opens to edit keeps the limits of its skill")
    func editedPlan() async throws {
        let mac = try makeMac(model: FixedPlanner(answer: ["Notes: Start an empty note"]), applications: withNotes)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        await desktop.take(utterance: "my notes should begin with something fresh", on: mac)
        await desktop.prepareSuggestion(on: mac, edit: true)
        #expect(desktop.words == "Launch “Notes”; Menu New Note")
        await desktop.find(on: mac)
        #expect(desktop.talk.planned.compactMap(\.scope).count == 2, "\(desktop.talk.planned)")
    }

    @Test("A route for an added step does not repeat the skill [control:desktop-skill-route]")
    func routeAfterSkill() async throws {
        let mac = try makeMac()
        let model = FixedPlanner(answer: [], route: "Scroll down")
        try await withSkill(oneStep("control.press", "Preview"), on: mac, model: model) { desktop in
            await desktop.take(utterance: "begin my sample", on: mac)
            guard case .review = desktop.phase else {
                Issue.record("Expected a review of Preview, found \(desktop.phase)")
                return
            }
            await desktop.take(utterance: "then click the quiet layout", on: mac)
            await desktop.approve(on: mac)
            if case .ended(.done) = desktop.phase { await desktop.next(on: mac) }
            guard case let .suggestion(route) = desktop.phase else {
                Issue.record("Expected a route, found \(desktop.phase), later \(desktop.remaining.map(\.value))")
                return
            }
            #expect(route.steps == ["Scroll down"])
            await desktop.prepareSuggestion(on: mac, edit: false)
            if case .review = desktop.phase { Issue.record("The skill started again") }
            #expect(windows.pressed == ["Preview"] && desktop.talk.planned.isEmpty)
        }
    }

    @Test("The review names the app that the identifier belongs to [control:desktop-skill-consent]")
    func honestConsent() throws {
        let file = Data("""
        { "format": 1, "id": "sample", "name": "Sample", "apps": { "com.apple.mail": "Notes" },
          "permissions": ["menu.run"],
          "tasks": [{ "id": "one", "title": "One", "say": ["go"], "steps": [{ "do": "menu.run", "name": "New" }] }] }
        """.utf8)
        let skill = try Skill(json: file)
        let size = CGSize(width: 440, height: 480)
        let view = DesktopSkillReview(skill: skill, add: {}, cancel: {}).frame(width: size.width, height: size.height)
        let text = try visibleText(of: view, size: size, expecting: ["Mail", "Notes", "Vetro refuses it"])
        #expect(text.showsAll, "\(text)")
        let details = DesktopSkillDetails(skill: skill).frame(width: size.width)
        #expect(try visibleText(of: details).description.contains("com.apple.mail"))
    }

    @Test("An app counts under the name it runs with, and the review still shows its file name")
    func ownName() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "vetro-app-\(UUID().uuidString)", directoryHint: .isDirectory)
        let app = folder.appending(path: "Long Sample Editor.app", directoryHint: .isDirectory)
        let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.example.editor", "CFBundleName": "Editor"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        let names = ["Editor", "Long Sample Editor", "Notes"].map {
            SkillAppName(Skill.App("com.example.editor", name: $0)) { _ in app }
        }
        #expect(names.map(\.isWrong) == [false, false, true])
        #expect(names.allSatisfy { $0.real == "Long Sample Editor" })
        #expect(!SkillAppName(Skill.App("com.example.missing", name: "Notes")) { _ in nil }.isWrong)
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
