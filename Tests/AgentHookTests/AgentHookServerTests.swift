import AgentHook
import Darwin
import Foundation
import Synchronization
import Testing

@Suite("Agent Hook Server Tests", .serialized, .timeLimit(.minutes(1)))
struct AgentHookServerTests {
    private let request = AgentHookRequest(folder: "/Users/a", command: "ls")

    @Test("Each answer goes back to the hook that asked [control:agent-link-answer]")
    func answerGoesBack() async {
        let path = Self.path()
        let second = Mutex<Bool?>(nil)
        let server = AgentHookServer(path: path) { request, reply in
            let isSent = reply.send(request.command == "ls" ? .allow : .denied)
            let again = reply.send(.allow)
            second.withLock { $0 = isSent && !again }
        }
        #expect(server.start())
        defer { server.stop() }

        #expect(await Self.ask(request, at: path) == .allow)
        #expect(await Self.ask(AgentHookRequest(folder: "/", command: "rm"), at: path) == .denied)
        #expect(second.withLock { $0 } == true)
    }

    @Test("With no app, the hook gives no decision [control:agent-link-closed]")
    func closedAppGivesNoDecision() async {
        let path = Self.path()
        #expect(await Self.ask(request, at: path) == .noDecision)

        let server = AgentHookServer(path: path) { _, reply in _ = reply.send(.allow) }
        #expect(server.start())
        server.stop()
        #expect(await Self.ask(request, at: path) == .noDecision)
    }

    @Test("A hook that goes away ends its request [control:agent-link-gone]")
    func hookThatGoesAwayEndsItsRequest() async throws {
        let path = Self.path()
        let (events, sent) = AsyncStream.makeStream(of: String.self)
        let server = AgentHookServer(path: path) { _, reply in
            sent.yield("asked")
            try? await Task.sleep(for: .seconds(30))
            sent.yield(Task.isCancelled ? "cancelled" : "slept")
            sent.yield(reply.send(.allow) ? "sent" : "not sent")
        }
        #expect(server.start())
        defer { server.stop() }
        var next = events.makeAsyncIterator()

        let descriptor = try #require(Self.connect(to: path))
        let frame = try #require(AgentHookFrame.encode(request))
        #expect(frame.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) } == frame.count)
        #expect(await next.next() == "asked")
        close(descriptor)

        #expect(await next.next() == "cancelled")
        #expect(await next.next() == "not sent")
    }

    @Test("A stop gives each waiting hook no decision, and a late answer goes nowhere [control:agent-link-stop]")
    func stopEndsAWaitingHook() async {
        let path = Self.path()
        let (events, sent) = AsyncStream.makeStream(of: String.self)
        let server = AgentHookServer(path: path) { _, reply in
            sent.yield("asked")
            try? await Task.sleep(for: .seconds(30))
            sent.yield(reply.send(.allow) ? "sent" : "not sent")
        }
        #expect(server.start())
        var next = events.makeAsyncIterator()
        let answer = Task { await Self.ask(request, at: path) }
        #expect(await next.next() == "asked")

        server.stop()

        #expect(await answer.value == .noDecision)
        #expect(await next.next() == "not sent")
    }

    @Test("A second app does not take the socket of the first, and it replaces a dead one [control:agent-link-taken]")
    func secondAppDoesNotTakeTheSocket() async {
        let path = Self.path()
        let first = AgentHookServer(path: path) { _, reply in _ = reply.send(.allow) }
        let second = AgentHookServer(path: path) { _, reply in _ = reply.send(.denied) }
        #expect(first.start())
        #expect(!second.start())
        #expect(await Self.ask(request, at: path) == .allow)

        first.stop()
        FileManager.default.createFile(atPath: path, contents: nil)
        #expect(second.start())
        #expect(await Self.ask(request, at: path) == .denied)
        second.stop()
    }

    @Test("The socket has a short place that does not depend on the home folder [control:agent-link-place]")
    func socketHasAShortPlace() {
        let host = "vetro.test.\(UUID().uuidString.prefix(8))"
        let path = AgentHookPlace.socket(host: host)
        #expect(AgentHookPlace.socket(host: "uk.co.comonad.vetro.host").utf8.count < 104)
        #expect(!path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))

        let server = AgentHookServer(path: path) { _, reply in _ = reply.send(.allow) }
        defer { try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        #expect(server.start())
        server.stop()
    }

    @Test("Only the user can open the folder and the socket [control:agent-link-private]")
    func onlyTheUserCanOpenTheSocket() throws {
        let path = Self.path()
        let server = AgentHookServer(path: path) { _, _ in }
        #expect(server.start())
        defer { server.stop() }

        let folder = (path as NSString).deletingLastPathComponent
        #expect(try Self.mode(of: folder) == 0o700)
        #expect(try Self.mode(of: path) == 0o600)
    }

    @Test("One more hook than the places gets no decision at once [control:agent-link-places]")
    func fullServerGivesNoDecision() async throws {
        let path = Self.path()
        let server = AgentHookServer(path: path) { _, reply in _ = reply.send(.allow) }
        #expect(server.start())
        defer { server.stop() }
        let waiting = try (0 ..< AgentHookServer.mostConnections).map { _ in try #require(Self.connect(to: path)) }
        defer { waiting.forEach { close($0) } }
        let end = ContinuousClock.now + .seconds(3)
        var answer = AgentHookAnswer.allow
        while answer == .allow, end > .now {
            answer = await Self.ask(request, at: path)
        }

        #expect(answer == .noDecision)
    }

    private static func path() -> String {
        "/tmp/vetro-ask-\(UUID().uuidString.prefix(8))/ask.sock"
    }

    private static func mode(of path: String) throws -> Int {
        let value = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]
        return try #require(value as? Int)
    }

    private static func ask(_ request: AgentHookRequest, at path: String) async -> AgentHookAnswer {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: AgentHookClient.ask(request, at: path))
            }
        }
    }

    private static func connect(to path: String) -> Int32? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8) + [0]) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0 ? descriptor : nil
    }
}
