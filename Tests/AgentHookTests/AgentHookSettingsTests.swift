import AgentHook
import Foundation
import Testing

@Suite("Agent Hook Settings Tests")
struct AgentHookSettingsTests {
    private static let helper = "/Applications/Vetro for Mac.app/Contents/Helpers/VetroAsk"

    private static let files = [
        "{\n  \"model\": \"opus\"\n}\n",
        """
        {"a":1,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]},"z":[1, 2.50,1e3]}
        """,
        """
        {
        \t"hooks": {
        \t\t"PermissionRequest": [
        \t\t\t{ "matcher": "Edit", "hooks": [ ] }
        \t\t]
        \t},
        \t"ü\\n\\"}": "a, ] }"
        }
        """,
        """
        { "env": { "hooks": "PermissionRequest" }, "permissions": { "deny": ["Read(.env)"] } }
        """
    ]

    @Test(
        "Turning on and off again gives back each byte of a file with values [control:agent-settings-undo]",
        arguments: files
    )
    func turningOffGivesBackEachByte(file: String) throws {
        let before = try AgentHookSettings(Data(file.utf8))
        let on = try before.turningOn(helper: Self.helper)

        #expect(!before.isOn(helper: Self.helper))
        #expect(on.isOn(helper: Self.helper))
        #expect(try on.turningOff() == before)
        #expect(try on.turningOn(helper: Self.helper) == on)
    }

    @Test(
        "An empty container does not stay after turning off [control:agent-settings-empty]",
        arguments: [
            ("{\"model\":\"opus\",\"hooks\":{}}", "{\"model\":\"opus\"}"),
            ("{\"hooks\":{\"PermissionRequest\":[]}}", "{}"),
            ("{ }", "{}")
        ]
    )
    func emptyContainerDoesNotStay(file: String, rest: String) throws {
        let on = try AgentHookSettings(Data(file.utf8)).turningOn(helper: Self.helper)

        #expect(try String(data: on.turningOff().data, encoding: .utf8) == rest)
    }

    @Test("An entry for fewer tools is not the entry of Vetro [control:agent-settings-tools]")
    func entryForFewerToolsIsNotOn() throws {
        let on = try AgentHookSettings(Data(Self.files[0].utf8)).turningOn(helper: Self.helper)
        let text = try #require(String(data: on.data, encoding: .utf8))
        let fewer = try AgentHookSettings(Data(text.replacingOccurrences(of: "Bash|Monitor", with: "Bash").utf8))

        #expect(!fewer.isOn(helper: Self.helper))
        #expect(try fewer.turningOn(helper: Self.helper) == on)
    }

    @Test("Turning on adds one entry and changes no other value [control:agent-settings-add]", arguments: files)
    func turningOnAddsOneEntry(file: String) throws {
        let on = try AgentHookSettings(Data(file.utf8)).turningOn(helper: Self.helper)
        var old = try values(Data(file.utf8))
        var new = try values(on.data)
        var oldHooks = old["hooks"] as? [String: Any] ?? [:]
        var newHooks = try #require(new["hooks"] as? [String: Any])
        let oldGroups = oldHooks["PermissionRequest"] as? [[String: Any]] ?? []
        let newGroups = try #require(newHooks["PermissionRequest"] as? [[String: Any]])

        #expect(newGroups.count == oldGroups.count + 1)
        #expect(try newGroups.last.map(text) == """
        {"hooks":[{"args":[],"command":"\(Self.helper)","timeout":150,"type":"command"}],"matcher":"Bash|Monitor"}
        """)
        #expect(try text(Array(newGroups.dropLast())) == text(oldGroups))
        for key in ["PermissionRequest"] {
            oldHooks[key] = nil
            newHooks[key] = nil
        }
        #expect(try text(newHooks) == text(oldHooks))
        old["hooks"] = nil
        new["hooks"] = nil
        #expect(try text(new) == text(old))
    }

    @Test("The settings name exactly the text that turning off takes out [control:agent-settings-own-text]")
    func ownTextIsExact() throws {
        let group = "{ \"matcher\": \"Bash|Monitor\", \"hooks\": [{ \"command\": \"\(Self.helper)\" }] }"
        let other = "{ \"matcher\": \"Edit\", \"hooks\": [] }"
        for (file, text) in [
            ("{\"hooks\":{\"PermissionRequest\":[\(group), \(other)]}}", group),
            (
                "{\"hooks\":{\"PermissionRequest\":[\(group)],\"PreToolUse\":[]}}",
                "\"PermissionRequest\":[\(group)]"
            ),
            (
                "{\"hooks\":{\"PermissionRequest\":[\(group)]},\"model\":\"opus\"}",
                "\"hooks\":{\"PermissionRequest\":[\(group)]}"
            ),
            ("{\"hooks\":{\"PermissionRequest\":[\(other)]}}", nil)
        ] as [(String, String?)] {
            #expect(try AgentHookSettings(Data(file.utf8)).ownTexts() == [text].compactMap(\.self))
        }
    }

    @Test("An app at a new place replaces its old entry [control:agent-settings-moved]")
    func movedAppReplacesItsEntry() throws {
        let old = "/Users/a/Downloads/VetroHost.app/Contents/Helpers/VetroAsk"
        let start = try AgentHookSettings(Data(Self.files[2].utf8))

        let moved = try start.turningOn(helper: old).turningOn(helper: Self.helper)

        #expect(try moved == start.turningOn(helper: Self.helper))
        #expect(!moved.isOn(helper: old))
    }

    @Test(
        "A hook of the person in the group of Vetro stays, and only the own hook goes [control:agent-settings-foreign]"
    )
    func hookOfThePersonStays() throws {
        let sound = "{\"type\":\"command\",\"command\":\"say done\"}"
        let own = "{\"type\":\"command\",\"command\":\"\(Self.helper)\"}"
        for hooks in ["\(sound),\(own)", "\(own),\(sound)", "\(own),\(sound),\(own)"] {
            func file(_ hooks: String) throws -> AgentHookSettings {
                try AgentHookSettings(Data("""
                {"hooks":{"PermissionRequest":[{"matcher":"Bash|Monitor","hooks":[\(hooks)]}]}}
                """.utf8))
            }
            let mixed = try file(hooks)
            #expect(mixed.isOn(helper: Self.helper))
            #expect(try mixed.turningOff() == file(sound))
            #expect(try mixed.ownTexts().allSatisfy { $0 == own })
        }
    }

    @Test(
        "A file that Vetro cannot read exactly is not changed [control:agent-settings-refused]",
        arguments: [
            ("", .notReadable),
            ("[]", .notReadable),
            ("{\"a\": }", .notReadable),
            ("{} // note", .notReadable),
            ("{\"hooks\": []}", .notReadable),
            ("{\"hooks\": {\"PermissionRequest\": {}}}", .notReadable),
            ("{\"hooks\": {}, \"hooks\": {}}", .repeatedKey)
        ] as [(String, AgentHookSettingsProblem)]
    )
    func unclearFileIsRefused(file: String, problem: AgentHookSettingsProblem) {
        #expect(throws: problem) { _ = try AgentHookSettings(Data(file.utf8)) }
    }

    private func values(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func text(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return try #require(String(data: data, encoding: .utf8))
    }
}
