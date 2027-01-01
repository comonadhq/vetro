import Foundation
import Testing
@testable import AgentHook

@Suite("An assistant on this Mac joins Ask with one command")
struct DesktopConnectionTests {
    private let helper = "/Applications/Vetro for Mac.app" + AgentHookSettings.helperPath

    @Test("Each assistant with a command gets the exact line to paste [control:assistant-commands]")
    func commands() {
        let place = "-- '/Applications/Vetro for Mac.app/Contents/Helpers/VetroAsk' --mcp"
        #expect(DesktopClient.codex.setup(helper: helper) == .commands(.init(
            add: "codex mcp add vetro \(place)",
            start: #"codex -c 'mcp_servers.vetro.default_tools_approval_mode="approve"'"#,
            check: "codex mcp list",
            remove: "codex mcp remove vetro"
        )))
        #expect(DesktopClient.openCode.setup(helper: helper) == .commands(.init(
            add: "opencode mcp add --global vetro \(place)", start: nil, check: "opencode mcp list", remove: nil
        )))
        #expect(DesktopClient.claude.setup(helper: helper) == .commands(.init(
            add: "claude mcp add --scope user vetro \(place)",
            start: "claude --allowedTools mcp__vetro",
            check: "claude mcp list",
            remove: "claude mcp remove --scope user vetro"
        )))
        #expect(DesktopClient.cursor.setup(helper: helper) == .file(".cursor/mcp.json"))
        for client in [DesktopClient.cursor, .code] {
            let file = client.wholeFile(helper: helper).map { Data($0.utf8) }
            #expect(throws: Never.self) { try #expect(!client.edit(data: file, helper: helper).adding, "\(client)") }
        }
    }

    @Test("A path with a quote stays one word of the shell [control:assistant-command-quotes]")
    func quotedPath() throws {
        let path = "/Applications/Owner's $HOME `id`.app" + AgentHookSettings.helperPath
        let words = ShellWord.quoted(path)
        let shell = Process()
        let output = Pipe()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "printf '%s|' \(words) end"]
        shell.standardOutput = output
        try shell.run()
        shell.waitUntilExit()
        let text = String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        #expect(text == path + "|end|")
    }

    @Test("OpenCode says its name, and Vetro edits no file that has a command [control:assistant-open-code]")
    func openCode() {
        #expect(DesktopClient(reportedName: "opencode") == .openCode)
        for client in [DesktopClient.codex, .openCode, .claude] {
            #expect(throws: DesktopClient.Problem.unsupported) { try client.edit(data: nil, helper: helper) }
        }
    }

    @Test("A first request waits for the click on Connect [control:assistant-waits-for-connect]")
    func waitsForConnect() async throws {
        let made = MadeFolders()
        let path = made.main.appending(path: "desktop.sock").path(percentEncoded: false)
        let exchange = DesktopExchange(Data())
        let server = AgentHookServer(path: path) { _, _ in }
        defer { server.stop() }
        async let peer = Task.detached { exchange.reach(path, within: .seconds(5)) }.value
        try await Task.sleep(for: .milliseconds(60))
        #expect(server.start())
        let found = await peer
        #expect(found != nil)
        found?.close()
    }

    @Test("The wait ends with its time and with a cancel [control:assistant-wait-ends]")
    func waitEnds() async throws {
        let path = MadeFolders().main.appending(path: "nobody.sock").path(percentEncoded: false)
        #expect(DesktopExchange(Data()).reach(path, within: .zero) == nil)
        #expect(DesktopExchange(Data()).reach(path, within: .milliseconds(20)) == nil)
        let exchange = DesktopExchange(Data())
        let clock = ContinuousClock()
        let start = clock.now
        async let peer = Task.detached { exchange.reach(path, within: .seconds(30)) }.value
        try await Task.sleep(for: .milliseconds(20))
        exchange.cancel()
        #expect(await peer == nil)
        #expect(start.duration(to: clock.now) < .seconds(5))
    }

    @Test("Only a request that can start a connection waits for it [control:assistant-wait-first]")
    func onlyAFirstRequestWaits() {
        let id = UUID()
        for call in [DesktopTool.look(""), .inspect("", .text), .screenshot, .open("Notes")] {
            #expect(call.startsConnection, "\(call)")
        }
        for call in [
            DesktopTool.click(id), .type(id, "a"), .scroll(down: true), .press("Back"), .drag(id, []), .stop
        ] {
            #expect(!call.startsConnection, "\(call)")
        }
    }

    @Test("The assistant learns at the start what the person must click [control:assistant-instructions]")
    func instructions() throws {
        var session = DesktopToolSession()
        let start = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#
        let reply = try #require(session.receive(Data(start.utf8)) { _, _ in nil })
        let packet = try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
        let text = try #require((packet["result"] as? [String: Any])?["instructions"] as? String)
        for words in ["Connect an Assistant…", "Allow proposals for actions", "2 minutes", "stays in that app"] {
            #expect(text.contains(words), "\(words)")
        }
        let look = AgentHookRequest(folder: "look", command: "{}")
        let late = try #require(DesktopToolSession.response(Data("2".utf8), nil, for: look))
        #expect(String(bytes: late, encoding: .utf8)?.contains("ask you again first") == true)
        let step = AgentHookRequest(folder: "press", command: #"{"command":"Zoom In"}"#)
        let lost = try #require(DesktopToolSession.response(Data("3".utf8), nil, for: step))
        #expect(String(bytes: lost, encoding: .utf8)?.contains("Start again with look") == true)
        let stop = AgentHookRequest(folder: "stop", command: "{}")
        let nothing = try #require(DesktopToolSession.response(Data("4".utf8), nil, for: stop))
        #expect(String(bytes: nothing, encoding: .utf8)?.contains("Nothing to stop") == true)
    }

    @Test("The hints of each tool claim only what always holds [control:assistant-tool-hints]")
    func hints() throws {
        var session = DesktopToolSession()
        for line in [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
        ] { _ = session.receive(Data(line.utf8)) { _, _ in nil } }
        let list = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#.utf8)
        let reply = try #require(session.receive(list) { _, _ in nil })
        let packet = try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
        let tools = try #require((packet["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.count == 9)
        for tool in tools {
            let name = try #require(tool["name"] as? String)
            let hints = try #require(tool["annotations"] as? [String: Bool])
            #expect(hints["readOnlyHint"] == ["look", "screenshot", "stop"].contains(name), "\(name)")
            #expect(hints["destructiveHint"] == (["type", "scroll"].contains(name) ? false : nil), "\(name)")
            #expect(hints["openWorldHint"] == nil, "\(name)")
        }
    }
}
