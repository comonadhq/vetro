import AgentHook
import Foundation
import Testing

struct DesktopClientSettingsTests {
    private static let clients = [DesktopClient.cursor, .code]
    let helper = "/Applications/Owner’s \"Test\" Vetro.app" + AgentHookSettings.helperPath

    @Test("New user configurations only add the local stdio helper", arguments: clients)
    func create(client: DesktopClient) throws {
        let plan = try client.edit(data: nil, helper: helper)
        #expect(plan.adding)
        #expect(plan.preview.contains("VetroAsk"))
        #expect(plan.preview.contains("--mcp"))
        let file = try #require(JSONSerialization.jsonObject(with: plan.result) as? [String: Any])
        let servers = try #require(file[client == .code ? "servers" : "mcpServers"] as? [String: [String: Any]])
        #expect(servers["vetro"]?["command"] as? String == helper)
        #expect(servers["vetro"]?["args"] as? [String] == ["--mcp"])
        let remove = try client.edit(data: plan.result, helper: helper)
        #expect(!remove.adding)
        #expect(try client.edit(data: remove.result, helper: helper).adding)
        #expect(throws: DesktopClient.Problem.conflict) {
            try client.edit(data: plan.result, helper: "/Other.app" + AgentHookSettings.helperPath)
        }
    }

    @Test("Adding and removing the helper preserves every byte of unrelated client entries")
    func roundTrip() throws {
        for client in Self.clients {
            let key = client == .code ? "servers" : "mcpServers"
            let sample = "{ \"ignored\": [1e3,2.50,\"🚲\"], \"\(key)\": {\"docs\":{\"command\":\"check\"}} }\n"
            let original = Data(sample.utf8)
            let connect = try client.edit(data: original, helper: helper)
            #expect(!connect.preview.contains("check"))
            let remove = try client.edit(data: connect.result, helper: helper)
            #expect(remove.result == original)
        }
    }

    @Test("Indented client files retain whitespace")
    func preserveIndented() throws {
        let original = Data("{\n  \"mcpServers\": {\n    \"docs\": { \"args\": [] }\n  }\n}\n".utf8)
        let plan = try DesktopClient.cursor.edit(data: original, helper: helper)
        let removal = try DesktopClient.cursor.edit(data: plan.result, helper: helper)
        #expect(removal.result == original)
    }

    @Test("An ambiguous file, alternate server or custom configuration cannot be overwritten")
    func preserve() {
        for sample in [
            "[]", "{", #"{"mcpServers":[]}"#, #"{"mcpServers":{},"mcpServers":{}}"#,
            #"{"mcpServers":{"vetro":{},"vetro":{}}}"#,
            #"{"mcpServers":{"vetro":{"command":"another"}}}"#,
            #"{"mcpServers":{"\u0076etro":null}}"#
        ] {
            #expect(throws: (any Error).self) { try DesktopClient.cursor.edit(data: Data(sample.utf8), helper: helper) }
        }
        #expect(throws: DesktopClient.Problem.unsupported) {
            try DesktopClient.cursor.edit(data: nil, helper: "/bad\nname.app" + AgentHookSettings.helperPath)
        }
    }
}
