import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters
@testable import VetroHost

private final class SlowRunningAppsPort: RunningApplicationsPort {
    private let isFirst = Mutex(true)
    private let goOn = DispatchSemaphore(value: 0)

    var isReading: Bool {
        isFirst.withLock { !$0 }
    }

    func finish() {
        goOn.signal()
    }

    func runningApps() -> RunningApps {
        let waits = isFirst.withLock { isFirst in
            defer { isFirst = false }
            return isFirst
        }
        if waits {
            _ = goOn.wait(timeout: .now() + 3)
        }
        return RunningApps(programPaths: [])
    }
}

extension HostUninstallTests {
    enum Slow: CaseIterable {
        case list
        case preview

        func request(_ id: UUID, path: String) -> ControlMessage {
            switch self {
            case .list: .listCareApps(requestID: id)
            case .preview: .requestCarePreview(requestID: id, target: .uninstall(bundlePath: path))
            }
        }
    }

    @Test(
        "A slow read of Remove App stops no input, and only the newest one waits [control:uninstall-one-waits]",
        .timeLimit(.minutes(1)),
        arguments: Slow.allCases
    )
    func slowReadStopsNoInput(slow: Slow) async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let port = SlowRunningAppsPort()
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: InMemoryCareAuditLog(),
            runningApps: port
        )
        let client = try await startPairedSession(on: controller)
        let requests = (0 ..< 5).map { _ in UUID() }
        for id in requests {
            try await sendControl(slow.request(id, path: fixture.sketchApp.path), on: client)
        }
        try await sendControl(.ping(timestampMs: 7), on: client)

        var order: [UUID?] = []
        while order.last != requests.last {
            let frame = try await client.receiveFrame()
            guard frame.channel == .control else {
                continue
            }
            switch try ControlMessage.decode(frame.payload) {
            case .pong(timestampMs: 7):
                order.append(nil)
                port.finish()
            case let .careAppList(list): order.append(list.requestID)
            case let .carePreview(preview): order.append(preview.requestID)
            default: break
            }
        }
        #expect(order == [nil, requests[0], requests[4]])
        await client.close()
        await controller.stopHosting()
    }

    @Test("A request that waits does not start on a Mac that locked itself [control:uninstall-waiting-locked]")
    func waitingRequestNeedsAnOpenMac() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let port = SlowRunningAppsPort()
        let power = UnlockTestPowerPort(initialLocked: false)
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: InMemoryCareAuditLog(),
            runningApps: port,
            power: power
        )
        let client = try await startPairedSession(on: controller)
        let running = UUID()
        try await sendControl(.listCareApps(requestID: running), on: client)
        let waiting = UUID()
        try await sendControl(.listCareApps(requestID: waiting), on: client)
        try await sendControl(.ping(timestampMs: 7), on: client)
        while try await client.receiveFrame().payload != ControlMessage.pong(timestampMs: 7).encode() {}

        power.setScreenLocked(true)
        port.finish()
        for request in [running, waiting] {
            let refusal = try await receiveCareActionResult(on: client)
            #expect(refusal.requestID == request && refusal.status == .refusedNotReady)
        }
        await client.close()
        await controller.stopHosting()
    }

    @Test(
        "A read that runs sends no app names after the Mac locks itself [control:uninstall-locked-read]",
        .timeLimit(.minutes(1)),
        arguments: Slow.allCases
    )
    func runningReadSendsNoNames(slow: Slow) async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let port = SlowRunningAppsPort()
        let power = UnlockTestPowerPort(initialLocked: false)
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: InMemoryCareAuditLog(),
            runningApps: port,
            power: power
        )
        let client = try await startPairedSession(on: controller)
        let id = UUID()
        try await sendControl(slow.request(id, path: fixture.sketchApp.path), on: client)
        try await waitUntilMain { port.isReading }

        power.setScreenLocked(true)
        port.finish()

        var answer: ControlMessage?
        while answer == nil {
            let frame = try await client.receiveFrame()
            guard frame.channel == .control else {
                continue
            }
            let message = try ControlMessage.decode(frame.payload)
            switch message {
            case .careAppList, .carePreview, .careActionResult: answer = message
            default: continue
            }
        }
        guard case let .careActionResult(refusal) = answer else {
            Issue.record("The Mac sent names: \(String(describing: answer))")
            return
        }
        #expect(refusal.requestID == id && refusal.status == .refusedNotReady)
        await client.close()
        await controller.stopHosting()
    }

    @Test(
        "A lock at the moment of the send gives a refusal and keeps the Session [control:uninstall-locked-send]",
        .timeLimit(.minutes(1))
    )
    func lockAtTheSendKeepsTheSession() async throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let power = UnlockTestPowerPort(initialLocked: false)
        let log = InMemoryCareAuditLog()
        let controller = try makeUninstallController(
            fixture: fixture,
            auditLog: log,
            runningApps: StubRunningApplicationsPort(),
            power: power
        )
        let client = try await startPairedSession(on: controller)
        let sessionID = controller.activeSessionID
        await controller.sessionArbiter?
            .setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
                power.setScreenLocked(true)
                try await proceed()
            }

        let id = UUID()
        try await sendControl(.listCareApps(requestID: id), on: client)
        let refusal = try await receiveCareActionResult(on: client)

        #expect(refusal.requestID == id && refusal.status == .refusedNotReady)
        #expect(sessionID != nil && controller.activeSessionID == sessionID)
        try await waitUntilMain { log.snapshot().count == 2 }
        #expect(log.snapshot().map(\.result) == ["started", "refused_not_ready"])
        await client.close()
        await controller.stopHosting()
    }

    @Test("An app stays while a program inside it runs [control:uninstall-helper-runs]", arguments: [true, false])
    func helperKeepsItsApp(canReadPrograms: Bool) throws {
        let fixture = try makeTempAppsFixture()
        defer { fixture.cleanup() }
        let helper = fixture.sketchApp.path + "/Contents/Library/LoginItems/Helper.app/Contents/MacOS/Helper"
        var port = StubRunningApplicationsPort()
        port.programPaths = canReadPrograms ? [helper, fixture.otherApp.path + "-old/Contents/MacOS/App"] : nil
        let uninstall = HostUninstall(
            homeDirectoryPath: fixture.homeDir.path,
            allowedApplicationRoots: [fixture.appsDir.path],
            hostBundlePath: fixture.vetroHostApp.path,
            files: CareFiles(trashDirectoryOverride: fixture.trashDir),
            runningApps: port
        )
        let reasons = Dictionary(uniqueKeysWithValues: uninstall.listInstalledApps(requestID: UUID()).apps.map {
            ($0.bundlePath, $0.denialReason)
        })
        #expect(reasons[fixture.sketchApp.path] == .some(.runningApp))
        #expect(reasons[fixture.otherApp.path] == .some(canReadPrograms ? nil : .runningApp))

        let preview = uninstall.buildPreview(
            requestID: UUID(),
            sessionID: UUID(),
            bundlePath: fixture.sketchApp.path
        )
        #expect(throws: HostUninstallRefusal.self) { try preview.get() }
    }

    @Test("The Mac finds each program that runs inside a folder [control:care-running-programs]")
    func macFindsProgramsInsideAFolder() throws {
        let program = try URL(filePath: CareFiles.canonicalRealPath(#require(Bundle.main.executablePath)))
        let running = WorkspaceRunningApplicationsPort().runningApps()
        let folder = program.deletingLastPathComponent().deletingLastPathComponent().path
        #expect(running.use(bundleID: nil, at: [folder]))
        #expect(!running.use(bundleID: nil, at: [folder + "-other"]))
    }
}
