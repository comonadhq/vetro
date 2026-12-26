import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@MainActor
private final class FakeOpenApps: OpenAppsPort {
    var apps: [OpenAppProcess] = []
    var refusesToClose: Set<pid_t> = []
    var hidden: [OpenAppProcess] = []
    private(set) var asked: [pid_t] = []
    nonisolated let samples: [ProcessSample]
    nonisolated let duringTheWalk = Mutex<@Sendable () -> Void> {}

    init(apps: [OpenAppProcess], samples: [ProcessSample]) {
        self.apps = apps
        self.samples = samples
    }

    func openApps() -> [OpenAppProcess] {
        apps
    }

    func quit(_ app: OpenAppProcess) -> Bool {
        asked.append(app.processID)
        if !refusesToClose.contains(app.processID) {
            apps.removeAll { $0 == app }
        }
        return true
    }

    func isRunning(_ app: OpenAppProcess) -> Bool {
        (apps + hidden).contains(app)
    }

    nonisolated func processes() -> [ProcessSample] {
        duringTheWalk.withLock(\.self)()
        return samples
    }
}

@Suite("Host Open Apps")
@MainActor
struct HostOpenAppsTests {
    private static let editor = app(10, "Editor", "com.example.editor")
    private static let browser = app(20, "Browser", "com.example.browser")
    private static let finder = app(30, "Finder", "com.apple.finder")
    private static let samples = [
        ProcessSample(
            processID: 10,
            parentID: 1,
            path: "/Applications/Editor.app/Contents/MacOS/Editor",
            memoryBytes: 100
        ),
        ProcessSample(
            processID: 20,
            parentID: 1,
            path: "/Applications/Browser.app/Contents/MacOS/Browser",
            memoryBytes: 200
        ),
        ProcessSample(processID: 21, parentID: 20, path: "/usr/libexec/tab", memoryBytes: 30),
        ProcessSample(processID: 22, parentID: 21, path: "/usr/libexec/tab", memoryBytes: 4),
        ProcessSample(
            processID: 23,
            parentID: 1,
            path: "/Applications/Browser.app/Contents/XPC/gpu",
            memoryBytes: 1000
        ),
        ProcessSample(processID: 40, parentID: 1, path: "/Applications/Browser.app.old/tool", memoryBytes: 9000)
    ]

    @Test("The memory of an app has its helpers, and the largest app is first [control:open-apps-memory]")
    func memoryHasTheHelpers() {
        let rows = OpenAppRules.memory(of: [Self.editor, Self.finder, Self.browser], processes: Self.samples)
        #expect(rows.map(\.app.name) == ["Browser", "Editor", "Finder"])
        #expect(rows.map(\.bytes) == [1234, 100, 0])
    }

    @Test("Quit asks one app to close and says if it closed [control:open-apps-quit]")
    func quitClosesOneApp() async throws {
        let (mac, port) = try await start()
        let list = try await mac.openApps()
        #expect(list.apps.map(\.name) == ["Browser", "Editor", "Finder"])
        #expect(list.apps.map(\.canQuit) == [true, true, false])

        #expect(try await mac.quit(10) == .quitResult(requestID: mac.lastID.value, .quit))
        port.refusesToClose = [20]
        #expect(try await mac.quit(20) == .quitResult(requestID: mac.lastID.value, .stillOpen))
        #expect(try await mac.quit(30) == .quitResult(requestID: mac.lastID.value, .cannotQuit))
        #expect(port.asked == [10, 20])
        #expect(mac.session.records(of: "quit_app").map(\.result) == [
            "started", "done", "started", "partial", "refused_running_app"
        ])
        #expect(mac.session.records(of: "quit_app").first?.paths == ["/Applications/Editor.app"])
        await mac.session.end()
    }

    @Test("An app that only leaves the Dock is still open")
    func hiddenAppIsStillOpen() async throws {
        let (mac, port) = try await start()
        _ = try await mac.openApps()
        port.hidden = [Self.editor]
        #expect(try await mac.quit(10) == .quitResult(requestID: mac.lastID.value, .stillOpen))
        await mac.session.end()
    }

    @Test("When the log takes no entry, no app gets the request")
    func noEntryNoQuit() async throws {
        let fixture = try CleanMacFixture()
        let port = FakeOpenApps(apps: [Self.editor], samples: Self.samples)
        let log = HostAuditLog(directoryURL: fixture.auditDirectory)
        let session = try await CleanMacSession.start(fixture: fixture, auditLog: log, openApps: port)
        let mac = OpenAppsSession(session: session)
        _ = try await mac.openApps()
        try FileManager.default.removeItem(at: fixture.auditDirectory)
        try Data("not a folder".utf8).write(to: fixture.auditDirectory)
        #expect(try await mac.quit(10) == .refused(requestID: mac.lastID.value, .failed))
        #expect(port.asked.isEmpty)
        await session.end()
    }

    @Test("A process that was not in the list, or that has a new owner, gets no request [control:open-apps-listed]")
    func unknownProcessIsRefused() async throws {
        let (mac, port) = try await start()
        #expect(try await mac.quit(10) == .quitResult(requestID: mac.lastID.value, .notInTheList))
        _ = try await mac.openApps()
        port.apps = [Self.app(10, "Other", "com.example.other")]
        #expect(try await mac.quit(10) == .quitResult(requestID: mac.lastID.value, .notInTheList))
        #expect(port.asked.isEmpty)
        await mac.session.end()
    }

    @Test("View-Only gets no app names and quits nothing [control:open-apps-view-only]")
    func viewOnlyIsRefused() async throws {
        let (mac, port) = try await start()
        _ = try await mac.openApps()
        await mac.session.controller.setViewOnly(true)
        #expect(try await mac.quit(10) == .refused(requestID: mac.lastID.value, .refusedViewOnly))
        let id = UUID()
        try await mac.send(.list(requestID: id))
        #expect(try await mac.answer(to: id) == .refused(requestID: id, .refusedViewOnly))
        #expect(port.asked.isEmpty)
        #expect(mac.session.records(of: "quit_app").map(\.result) == ["refused_view_only"])
        await mac.session.end()
    }

    @Test("A locked Mac gives no app names and quits nothing until the unlock [control:open-apps-locked]")
    func lockedMacGivesNoApps() async throws {
        let (mac, port) = try await start()
        _ = try await mac.openApps()
        mac.session.fixture.power.setScreenLocked(true)
        #expect(try await mac.quit(10) == .refused(requestID: mac.lastID.value, .refusedNotReady))
        let id = UUID()
        try await mac.send(.list(requestID: id))
        #expect(try await mac.answer(to: id) == .refused(requestID: id, .refusedNotReady))
        #expect(port.asked.isEmpty)
        #expect(mac.session.records(of: "quit_app").map(\.result) == ["refused_not_ready"])

        mac.session.fixture.power.setScreenLocked(false)
        #expect(try await mac.openApps().apps.count == 3)
        #expect(try await mac.quit(10) == .quitResult(requestID: mac.lastID.value, .quit))
        await mac.session.end()
    }

    @Test("A stop of the sharing on the Mac also ends the list of open apps [control:open-apps-stopped]")
    func stopOnTheMacEndsTheList() async throws {
        let (mac, port) = try await start()
        _ = try await mac.openApps()
        mac.session.controller.surfaceState.isCaptureSuppressedByUserStop = true
        let id = UUID()
        try await mac.send(.list(requestID: id))
        #expect(try await mac.answer(to: id) == .refused(requestID: id, .refusedNotReady))
        #expect(try await mac.quit(10) == .refused(requestID: mac.lastID.value, .refusedNotReady))
        #expect(port.asked.isEmpty)

        mac.session.controller.surfaceState.isCaptureSuppressedByUserStop = false
        #expect(try await mac.openApps().apps.count == 3)
        await mac.session.end()
    }

    @Test("A list that is on its way when the Mac locks does not go out [control:open-apps-locked-late]")
    func lateLockStopsTheList() async throws {
        let (mac, port) = try await start()
        let power = mac.session.fixture.power
        port.duringTheWalk.withLock { $0 = { power.setScreenLocked(true) } }
        let id = UUID()
        try await mac.send(.list(requestID: id))
        #expect(try await mac.answer(to: id) == .refused(requestID: id, .refusedNotReady))
        await mac.session.end()
    }

    @Test("Many requests give few answers, and a repeated Quit asks one time [control:answers-open-apps]")
    func manyRequestsGiveFewAnswers() async throws {
        let (mac, port) = try await start()
        _ = try await mac.openApps()
        port.refusesToClose = [20]
        let peer = try mac.session.peer
        let requests = (0 ..< 20).map { _ in UUID() }
        func answers(to message: (UUID) -> OpenAppsMessage, until last: Int) async throws -> [Int?] {
            for id in requests {
                mac.session.controller.handleOpenApps(message(id), peer: peer)
            }
            var answered: [UUID] = []
            while answered.last != requests[last] {
                try await answered.append(mac.nextAnswer())
            }
            return answered.map(requests.firstIndex)
        }

        #expect(try await answers(to: { .list(requestID: $0) }, until: 19) == [0, 19])
        #expect(try await answers(to: { .quit(requestID: $0, processID: 99) }, until: 19) == [0, 19])
        #expect(try await answers(to: { .quit(requestID: $0, processID: 20) }, until: 0) == [0])
        #expect(port.asked == [20])
        await mac.session.end()
    }

    @Test("Vetro and the Finder stay open")
    func ownAppAndFinderStayOpen() {
        #expect(!OpenAppRules.canQuit(Self.finder))
        #expect(!OpenAppRules.canQuit(Self.app(1, "Vetro", "uk.co.comonad.vetro.host")))
        #expect(OpenAppRules.canQuit(Self.app(1, "Tool", nil)))
    }

    private static func app(_ id: pid_t, _ name: String, _ bundleID: String?) -> OpenAppProcess {
        OpenAppProcess(
            processID: id,
            launchDate: Date(timeIntervalSince1970: 1000),
            name: name,
            bundleID: bundleID,
            bundlePath: "/Applications/\(name).app"
        )
    }

    private func start() async throws -> (OpenAppsSession, FakeOpenApps) {
        let port = FakeOpenApps(apps: [Self.editor, Self.finder, Self.browser], samples: Self.samples)
        let session = try await CleanMacSession.start(openApps: port)
        return (OpenAppsSession(session: session), port)
    }
}

@MainActor
private struct OpenAppsSession {
    let session: CleanMacSession
    let lastID = LastRequest()

    final class LastRequest {
        var value = UUID()
    }

    func send(_ message: OpenAppsMessage) async throws {
        try await session.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.openApps(message).encode())
        )
    }

    func answer(to id: UUID) async throws -> OpenAppsMessage {
        try await session.receive { message in
            guard case let .openApps(answer) = message else {
                return nil
            }
            return switch answer {
            case .apps(id, _), .quitResult(id, _), .refused(id, _): answer
            default: nil
            }
        }
    }

    func nextAnswer() async throws -> UUID {
        try await session.receive { message in
            guard case let .openApps(answer) = message else {
                return nil
            }
            return switch answer {
            case let .apps(id, _), let .quitResult(id, _), let .refused(id, _): id
            case .list, .quit: nil
            }
        }
    }

    func openApps() async throws -> OpenAppList {
        let id = UUID()
        try await send(.list(requestID: id))
        guard case let .apps(_, list) = try await answer(to: id) else {
            throw CancellationError()
        }
        return list
    }

    func quit(_ processID: pid_t) async throws -> OpenAppsMessage {
        let id = UUID()
        lastID.value = id
        try await send(.quit(requestID: id, processID: processID))
        return try await answer(to: id)
    }
}
