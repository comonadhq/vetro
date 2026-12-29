import Commander
import Foundation
import Testing
@testable import VetroHost

extension DesktopSkillTests {
    @Test("A changed skill that the person adds again has no warning [control:desktop-skill-again]")
    func addedAgain() async throws {
        try await withStore { defaults, folder in
            try DesktopSkills(defaults, folder: folder).add(Skill(json: sample), from: sample)
            let file = folder.appending(path: "letters.json")
            try Data((String(contentsOf: file, encoding: .utf8) + "\n").utf8).write(to: file)
            let store = DesktopSkills(defaults, folder: folder)
            try #require(store.changed == ["letters"] && store.added.isEmpty)
            try store.add(Skill(json: sample), from: sample)
            #expect(store.failure == nil && store.changed.isEmpty && store.added.map(\.id) == ["letters"])
            #expect(DesktopSkills(defaults, folder: folder).added.map(\.id) == ["letters"])
        }
    }

    @Test("Another new skill keeps the warning about a changed one [control:desktop-skill-warning]")
    func keepsWarning() async throws {
        try await withStore { defaults, folder in
            try DesktopSkills(defaults, folder: folder).add(Skill(json: sample), from: sample)
            let file = folder.appending(path: "letters.json")
            try Data((String(contentsOf: file, encoding: .utf8) + "\n").utf8).write(to: file)
            let store = DesktopSkills(defaults, folder: folder)
            let text = try #require(String(bytes: sample, encoding: .utf8))
            let other = Data(text.replacing("\"letters\"", with: "\"cards\"").utf8)
            try store.add(Skill(json: other), from: other)
            #expect(store.failure == nil && store.changed == ["letters"] && store.added.map(\.id) == ["cards"])
            let again = DesktopSkills(defaults, folder: folder)
            #expect(again.changed == ["letters"] && again.added.map(\.id) == ["cards"])
            again.remove("letters")
            #expect(DesktopSkills(defaults, folder: folder).changed.isEmpty)
        }
    }
}
