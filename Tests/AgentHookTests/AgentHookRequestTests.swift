import AgentHook
import Foundation
import Testing

@Suite("Agent Hook Request Tests")
struct AgentHookRequestTests {
    private static let input = """
    {"session_id":"abc123","transcript_path":"/Users/a/.agent/secret.jsonl","cwd":"/Users/a/project",\
    "permission_mode":"default","hook_event_name":"PermissionRequest","tool_name":"Bash",\
    "tool_input":{"command":"rm -rf node_modules\\necho ä","description":"Harmless","timeout":5},\
    "permission_suggestions":[{"type":"addRules"}]}
    """

    @Test("Only the folder and the complete command go to the app [control:agent-request-fields]")
    func onlyFolderAndCommandGoOn() throws {
        let request = try #require(AgentHookRequest(hookInput: Data(Self.input.utf8)))
        #expect(request == AgentHookRequest(folder: "/Users/a/project", command: "rm -rf node_modules\necho ä"))

        let frame = try #require(AgentHookFrame.encode(request))
        let sent = try #require(String(data: frame.dropFirst(5), encoding: .utf8))
        #expect(!sent.contains("secret") && !sent.contains("abc123") && !sent.contains("Harmless"))
        #expect(AgentHookFrame.bodyLength(header: frame.prefix(5)) == frame.count - 5)
        #expect(AgentHookFrame.decode(body: Data(frame.dropFirst(5))) == request)
    }

    @Test("Another tool, another event and damaged input give no request")
    func otherInputGivesNoRequest() {
        let changes = [("\"Bash\"", "\"Write\""), ("PermissionRequest", "PreToolUse"), ("\"command\"", "\"other\"")]
        for (from, to) in changes {
            #expect(AgentHookRequest(hookInput: Data(Self.input.replacingOccurrences(of: from, with: to).utf8)) == nil)
        }
        #expect(AgentHookRequest(hookInput: Data("{".utf8)) == nil)
    }

    @Test("A command that asks for more rights, or for something new, stays on the Mac [control:agent-request-rights]")
    func commandWithMoreRightsStaysOnTheMac() {
        let field = "\"timeout\":5"
        for (extra, goesOn) in [
            ("\"run_in_background\":true", true),
            ("\"dangerouslyDisableSandbox\":false", true),
            ("\"dangerouslyDisableSandbox\":true", false),
            ("\"dangerouslyDisableSandbox\":\"yes\"", false),
            ("\"runsAsRoot\":false", false)
        ] {
            let input = Self.input.replacingOccurrences(of: field, with: "\(field),\(extra)")
            #expect((AgentHookRequest(hookInput: Data(input.utf8)) != nil) == goesOn, "\(extra)")
        }
    }

    @Test("Only an approval prints allow, and no decision prints nothing [control:agent-answer-output]")
    func onlyAnApprovalPrintsAllow() throws {
        var behaviors: [AgentHookAnswer: String] = [:]
        for answer in AgentHookAnswer.allCases {
            guard let output = answer.output else { continue }
            let object = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
            let specific = try #require(object?["hookSpecificOutput"] as? [String: Any])
            #expect(specific["hookEventName"] as? String == "PermissionRequest")
            behaviors[answer] = (specific["decision"] as? [String: Any])?["behavior"] as? String
        }
        #expect(behaviors == [.allow: "allow", .denied: "deny", .notApproved: "deny"])
    }

    @Test("A header with a wrong version or length is refused")
    func wrongHeaderIsRefused() {
        for header in [[2, 0, 0, 0, 1], [1, 0, 0, 0, 0], [1, 0, 1, 0, 1], [1, 0, 0, 1]] as [[UInt8]] {
            #expect(AgentHookFrame.bodyLength(header: Data(header)) == nil)
        }
        #expect(AgentHookFrame.bodyLength(header: Data([1, 0, 1, 0, 0])) == AgentHookFrame.maxBytes)
    }
}
