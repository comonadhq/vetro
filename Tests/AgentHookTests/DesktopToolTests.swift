import Foundation
import Synchronization
import Testing
@testable import AgentHook

struct DesktopToolTests {
    @Test("Only known app names from the initial handshake reach the Mac review")
    func appNames() throws {
        for client in DesktopClient.allCases {
            #expect(DesktopClient(reportedName: client.rawValue) == client)
        }
        for name in ["Codex · Approved", "Cursor\nOther", "VS Code\u{202E}", "", String(repeating: "x", count: 500)] {
            #expect(DesktopClient(reportedName: name) == nil)
        }
        var session = DesktopToolSession()
        var calls: [AgentHookRequest] = []
        func send(_ line: String) {
            _ = session.receive(Data(line.utf8)) { call, _ in
                calls.append(call)
                return nil
            }
        }
        send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"codex-mcp-client"}}}"#)
        send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        send(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"clientInfo":{"name":"Cursor"}}}"#)
        send(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"look","clientInfo":{"name":"Cursor"}}}"#)
        let first = try #require(calls.first)
        let frame = try #require(AgentHookFrame.encode(first))
        let request = try #require(AgentHookFrame.decode(body: Data(frame.dropFirst(5))))
        #expect(calls.count == 1 && request.reportedClient == .codex)
        #expect(DesktopTool(request: request) == .look(""))
    }

    @Test("The local tools accept only bounded, explicit actions")
    func requests() throws {
        func parse(_ name: String, _ fields: [String: String]) throws -> DesktopTool? {
            let json = try JSONEncoder().encode(fields)
            return try DesktopTool(request: .init(folder: name, command: #require(String(data: json, encoding: .utf8))))
        }
        let target = UUID()
        #expect(try parse("click", ["target": target.uuidString]) == .click(target))
        #expect(try parse("click", ["target": "5"]) == nil)
        #expect(try parse("click", ["target": target.uuidString, "approve": "yes"]) == nil)
        #expect(try parse("type", ["target": target.uuidString, "text": "literal\nReturn"]) == nil)
        #expect(try parse("type", ["target": target.uuidString, "text": "one then two"]) == .type(
            target,
            "one then two"
        ))
        #expect(try parse("press", ["command": "Find Next"]) == .press("Find Next"))
        #expect(try parse("press", ["command": "Return"]) == nil)
        #expect(try parse("scroll", ["direction": "down"]) == .scroll(down: true))
        #expect(try parse("look", ["find": String(repeating: "x", count: 513)]) == nil)
        #expect(try parse("look", ["include": "text"]) == .inspect("", .text))
        #expect(try parse("look", ["include": "menus"]) == nil)
        #expect(try parse("look", ["include": "window"]) == .inspect("", .window))
        #expect(try parse("scroll", ["direction": "up", "target": target.uuidString]) ==
            .scroll(down: false, target: target))
        #expect(try parse("scroll", ["direction": "up", "target": "unknown"]) == nil)
        #expect(try parse("look", ["include": "drawings"]) == .inspect("", .drawings))
        #expect(try parse("open", ["destination": "Notes"]) == .open("Notes"))
        #expect(try parse("screenshot", [:]) == .screenshot)
        #expect(try parse("screenshot", ["all": "true"]) == nil)
        for path in ["1,1 2,100", "1,1 0,2", "2,3", "-1,2 4,8", "1,1 8,nan"] {
            #expect(try parse("drag", ["target": target.uuidString, "path": path]) == nil)
        }
        #expect(try parse("drag", ["target": target.uuidString, "path": "1,1 8,20"]) ==
            .drag(target, [CGPoint(x: 1, y: 1), CGPoint(x: 8, y: 20)]))
        #expect(try parse("approve", [:]) == nil)
    }

    @Test("The helper can interrupt a pending call and never queues a second action", arguments: [true, false])
    func interrupt(stop: Bool) throws {
        let answers = Mutex<[String]>([])
        let waiting = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let cancelled = DispatchSemaphore(value: 0)
        var stream = DesktopToolStream(write: { data in
            answers.withLock { $0.append(String(data: data, encoding: .utf8) ?? "") }
            if answers.withLock({ $0.count }) == 5 { cancelled.signal() }
        }, call: { _, exchange in
            waiting.signal()
            let end = ContinuousClock.now + .seconds(2)
            while !exchange.cancelled, end > .now { Thread.sleep(forTimeInterval: 0.002) }
            if exchange.cancelled { done.signal() }
            return "late reply"
        })
        func line(_ text: String) { stream.receive(Data(text.utf8)) }
        line(#"{"jsonrpc":"2.0","id":"abc","method":"initialize"}"#)
        line(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        line(#"{"jsonrpc":"2.0","id":42,"method":"tools/call","params":{"name":"look"}}"#)
        try #require(waiting.wait(timeout: .now() + 1) == .success)
        line(#"{"jsonrpc":"2.0","id":44,"method":"tools/call","params":{"name":"look"}}"#)
        line(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"42"}}"#)
        line(#"{"jsonrpc":"2.0","id":45,"method":"ping"}"#)
        #expect(done.wait(timeout: .now() + 0.01) == .timedOut)
        if stop {
            line(#"{"jsonrpc":"2.0","id":46,"method":"tools/call","params":{"name":"stop"}}"#)
            #expect(cancelled.wait(timeout: .now() + 1) == .success)
        } else {
            line(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":42}}"#)
        }
        #expect(done.wait(timeout: .now() + 1) == .success)
        let replies = answers.withLock { $0 }
        #expect(replies.count == (stop ? 5 : 3))
        #expect(replies.contains { $0.contains("Another step") })
        #expect(!replies.contains { $0.contains("late reply") })
    }

    @Test("Only initialized tools can send a call and the helper never offers approval")
    func session() throws {
        var requests: [AgentHookRequest] = []
        var session = DesktopToolSession()
        func respond(_ payload: String) -> String {
            session.receive(Data(payload.utf8)) { message, token in
                requests.append(message)
                return DesktopToolSession.response(token, "Reviewed", for: message)
            }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        let list = #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#
        #expect(respond(list).contains("Initialize first"))
        #expect(respond(#"{"jsonrpc":"2.0","id":"a","method":"initialize"}"#).contains("protocolVersion"))
        #expect(respond(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).isEmpty)
        let capabilities = respond(list)
        struct Tool: Decodable { let name: String }
        struct List: Decodable { let tools: [Tool] }
        struct Response: Decodable { let result: List }
        let catalog = try JSONDecoder().decode(Response.self, from: Data(capabilities.utf8))
        #expect(catalog.result.tools.map(\.name) == [
            "look", "click", "type", "scroll", "press", "drag", "open", "screenshot", "stop"
        ])
        let call = #"""
        {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"look","arguments":{"find":"Zoom"}}}
        """#
        #expect(respond(call).contains("Reviewed"))
        #expect(requests.count == 1)
        #expect(try DesktopTool(request: #require(requests.first)) == .look("Zoom"))
        #expect(respond(call.replacingOccurrences(of: "look", with: "approve")).contains("error"))
        #expect(requests.count == 1)
    }
}
