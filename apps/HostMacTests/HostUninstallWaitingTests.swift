import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import VetroHost

private final class SlowRunningAppsPort: RunningApplicationsPort {
    private let isFirst = Mutex(true)
    private let goOn = DispatchSemaphore(value: 0)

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
            try await sendControl(
                slow == .list
                    ? .listCareApps(requestID: id)
                    : .requestCarePreview(requestID: id, target: .uninstall(bundlePath: fixture.sketchApp.path)),
                on: client
            )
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
        try await sendControl(.listCareApps(requestID: UUID()), on: client)
        let waiting = UUID()
        try await sendControl(.listCareApps(requestID: waiting), on: client)
        try await sendControl(.ping(timestampMs: 7), on: client)
        while try await client.receiveFrame().payload != ControlMessage.pong(timestampMs: 7).encode() {}

        power.setScreenLocked(true)
        port.finish()
        let refusal = try await receiveCareActionResult(on: client)
        #expect(refusal.requestID == waiting && refusal.status == .refusedNotReady)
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
