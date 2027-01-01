import Foundation
import Testing
@testable import AgentHook

@Suite("An assistant on this Mac joins Ask with one command")
struct DesktopConnectionTests {
    private let helper = "/Applications/Vetro for Mac.app" + AgentHookSettings.helperPath

    @Test("Each assistant with a command gets the exact line to paste [control:assistant-commands]")
    func commands() {
        let place = "-- '/Applications/Vetro for Mac.app/Contents/Helpers/VetroAsk' --mcp"
        #expect(DesktopClient.codex.commands(helper: helper) == .init(
            add: "codex mcp add vetro \(place)", check: "codex mcp list", remove: "codex mcp remove vetro"
        ))
        #expect(DesktopClient.openCode.commands(helper: helper) == .init(
            add: "opencode mcp add --global vetro \(place)", check: "opencode mcp list", remove: nil
        ))
        #expect(DesktopClient.claude.commands(helper: helper) == .init(
            add: "claude mcp add --scope user vetro \(place)",
            check: "claude mcp list",
            remove: "claude mcp remove --scope user vetro"
        ))
        for client in DesktopClient.allCases {
            #expect(client.commands(helper: helper) != nil || client.settingsFile != nil, "\(client)")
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

    @Test("OpenCode says its name, and Vetro never edits its file [control:assistant-open-code]")
    func openCode() {
        #expect(DesktopClient(reportedName: "opencode") == .openCode)
        #expect(DesktopClient.openCode.settingsFile == nil)
        #expect(throws: DesktopClient.Problem.unsupported) {
            try DesktopClient.openCode.edit(data: nil, helper: helper)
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
        #expect(text.contains("Connect an Assistant…") && text.contains("2 minutes"))
    }
}
