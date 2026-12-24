import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

private final class ThreadRecordingLog: CareAuditLogging {
    let protectedDirectoryPath = "/var/empty/vetro-audit"
    private let calls = Mutex<(count: Int, onMain: Int)>((0, 0))

    var snapshot: (count: Int, onMain: Int) {
        calls.withLock { $0 }
    }

    func reserveForConfirm(_: CareAuditAttempt) -> CareAuditReservationToken? {
        note()
        return CareAuditReservationToken()
    }

    func completeConfirm(_: CareAuditAttempt, reservation _: CareAuditReservationToken) -> Bool {
        note()
        return true
    }

    func record(_: CareAuditAttempt) -> Bool {
        note()
        return true
    }

    private func note() {
        let isMain = Thread.isMainThread
        calls.withLock { $0 = ($0.count + 1, $0.onMain + (isMain ? 1 : 0)) }
    }
}

extension HostCleanMacTests {
    @Test("View-Only that turns on and off while the log writes still ends the clean")
    func viewOnlyToggleEndsTheClean() async throws {
        let fixture = try CleanMacFixture()
        let log = GatedPreflightAuditLog(protectedDirectoryPath: fixture.auditDirectory.path)
        let mac = try await CleanMacSession.start(fixture: fixture, auditLog: log)
        let scan = try await mac.scan()
        async let result = mac.clean(scan, [.cachesAndLogs: ["~/Library/Caches/com.example.tool"]])
        #expect(await Task.detached { log.waitUntilPreflightEntered() }.value)
        await mac.controller.setViewOnly(true)
        await mac.controller.setViewOnly(false)
        log.releasePreflight()

        #expect(try await result.end == .lostControl)
        #expect(fixture.exists("Library/Caches/com.example.tool/deep/item.bin"))
        await mac.end()
    }

    @Test("The log never writes on the main thread")
    func logWritesOffTheMainThread() async throws {
        let log = ThreadRecordingLog()
        let mac = try await CleanMacSession.start(auditLog: log)
        let scan = try await mac.scan()
        _ = try await mac.clean(scan, [.cachesAndLogs: ["~/Library/Caches/com.example.tool"]])
        try await waitUntilMain { log.snapshot.count == 4 }
        #expect(log.snapshot.onMain == 0)
        await mac.end()
    }

    @Test("A request before the greeting is refused and is in the log", arguments: ["cleanup_preview", "quit_app"])
    func requestBeforeTheGreetingIsRefused(action: String) async throws {
        let fixture = try CleanMacFixture()
        let log = InMemoryCareAuditLog()
        let controller = try fixture.controller(auditLog: log)
        try await controller.startHosting(port: 0)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: #require(controller.listeningPort),
            hostPublicKey: #require(controller.hostPublicKey),
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Early iPhone"
        )
        let requestID = UUID()
        let message: ControlMessage = action == "quit_app"
            ? .openApps(.quit(requestID: requestID, processID: 1))
            : .cleanup(.scan(requestID: requestID))
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))

        try await waitUntilMain { !log.snapshot().isEmpty }
        #expect(log.snapshot().map(\.action) == [action])
        #expect(log.snapshot().map(\.result) == ["refused_not_ready"])
        #expect(log.snapshot().map(\.requestID) == [requestID.uuidString])
        await client.close()
        await controller.stopHosting()
    }

    @Test("A second scan replaces the first one, and the first scan sends no list that a person can confirm")
    func secondScanReplacesTheFirst() async throws {
        let mac = try await CleanMacSession.start()
        let first = UUID()
        let second = UUID()
        try await mac.send(.scan(requestID: first))
        try await mac.send(.scan(requestID: second))
        let scan = try await mac.receiveScan(requestID: second)
        #expect(scan.groups.map(\.kind) == CleanupGroupKind.allCases)
        #expect(mac.controller.care.previewLedger.latestPreview?.previewID == scan.previewID)
        await mac.end()
    }

    @Test("A folder that a tool uses after the scan stays")
    func folderInUseAfterTheScanStays() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        let deepFile = CleanMacFixture.project + "/deep/item.bin"
        try mac.fixture.setChange(of: deepFile, to: CleanMacFixture.later().addingTimeInterval(-60))
        let result = try await mac.clean(scan, [.buildData: ["~/" + CleanMacFixture.project]])
        #expect(result.groups.first?.kept.map(\.reason) == [.inUse])
        #expect(mac.fixture.exists(deepFile))
        await mac.end()
    }

    @Test("A simulator that starts while the Mac measures it stays")
    func simulatorThatStartsStays() throws {
        let fixture = try CleanMacFixture()
        var found: [CleanupTarget] = []
        fixture.scanner().scan(shouldStop: { false }, report: { step in
            if case let .group(group, targets) = step, group.kind == .simulators {
                found = targets
            }
        })
        let system = fixture.system
        let remover = CleanupRemover(scanner: fixture.scanner(now: {
            system.change { state in
                state.simulators = state.simulators.map {
                    CleanupSimulator(id: $0.id, name: $0.name, isShutDown: false, lastUse: nil)
                }
            }
            return ContinuousClock.now
        }))
        let end = try remover.remove(#require(found.first), inStep: { step in step()
            return true
        })
        #expect(end == .kept(.inUse, removedBytes: 0, recoveryPath: nil))
        #expect(system.deletedSimulators.isEmpty)
    }

    @Test("A simulator stays when the right goes away directly before the delete")
    func simulatorNeedsTheRight() async throws {
        let access = StubAccessibilityChecker(trusted: true)
        let mac = try await CleanMacSession.start(accessibility: access)
        let scan = try await mac.scan()
        mac.fixture.system.change { $0.beforeDelete = { access.setTrusted(false) } }
        let path = "~/" + CleanMacFixture.devices + CleanMacFixture.shutDownSimulator.uuidString
        let result = try await mac.clean(scan, [.simulators: [path]])
        #expect(result.end == .lostControl)
        #expect(mac.fixture.system.deletedSimulators.isEmpty)
        await mac.end()
    }

    @Test("The progress counts only bytes that leave the disk, and many folders send few messages")
    func progressIsTrueAndShort() async throws {
        let mac = try await CleanMacSession.start()
        for index in 0 ..< 1500 {
            try mac.fixture.write("Library/Caches/com.example.tool/many/\(index)/file", bytes: 4096)
        }
        let scan = try await mac.scan()
        let moved = try await mac.progress(scan, [.largeFiles: ["~/Documents/holiday.mov"]])
        #expect(!moved.isEmpty && moved.allSatisfy { $0.removedBytes == 0 })
        let second = try await mac.scan()
        let freed = try await mac.progress(second, [.cachesAndLogs: ["~/Library/Caches/com.example.tool"]])
        #expect(freed.last?.removedBytes == 8192 + 1500 * 4096)
        #expect(freed.count < 40)
        await mac.end()
    }

    @Test("After a stop, the result counts each item that stays")
    func stoppedGroupCountsTheRest() throws {
        let target = CleanupTarget(
            kind: .cachesAndLogs,
            displayPath: "~/Library/Caches/a",
            path: "/a",
            rootPath: "/",
            identity: CareFileIdentity(device: 1, inode: 1),
            simulatorID: nil
        )
        var tally = CleanupGroupTally(CleanupChosenGroup(kind: .cachesAndLogs, targets: [target, target, target]))
        tally.note(.ended(target, .removed(bytes: 5)))
        tally.note(.ended(target, .interrupted(removedBytes: 1, recoveryPath: nil)))
        let result = try #require(tally.result())
        #expect(result.removedCount == 1)
        #expect(result.keptCount == 2)
    }

    @Test("The log names only the folders that the Mac read")
    func logNamesTheReadFolders() async throws {
        let mac = try await CleanMacSession.start()
        mac.fixture.system.change { $0.access = .ownFolders }
        _ = try await mac.scan()
        try await waitUntilMain { mac.records(of: "cleanup_preview").count == 2 }
        let paths = try #require(mac.records(of: "cleanup_preview").last?.paths)
        #expect(paths.contains("~/Library/Caches"))
        #expect(!paths.contains("~/.Trash") && !paths.contains("~"))
        await mac.end()
    }

    @Test("The end of a scan does not end a clean that has the same request ID")
    func scanDoesNotEndAClean() async throws {
        let mac = try await CleanMacSession.start()
        let goOn = DispatchSemaphore(value: 0)
        mac.fixture.system.change { $0.beforeDelete = { _ = goOn.wait(timeout: .now() + 5) } }
        let scan = try await mac.scan()
        let simulators = try CleanupSelection([CleanupChoice(kind: .simulators, itemIndexes: [0])])
        try await mac.send(.clean(requestID: scan.requestID, previewID: scan.previewID, simulators))
        try await waitUntilMain {
            mac.records(of: "cleanup_preview").count == 2 && mac.records(of: "cleanup_confirm").count == 1
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(mac.controller.care.cleanupRun?.work == .cleaning)
        goOn.signal()
        guard case .result = try await mac.next(for: scan.requestID) else {
            Issue.record("Expected a result")
            return
        }
        await mac.end()
    }

    @Test("The end of the Session stops a clean, and the Mac keeps running")
    func endOfTheSessionStopsTheClean() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        let caches = try CleanupSelection([CleanupChoice(kind: .cachesAndLogs, itemIndexes: [0])])
        try await mac.send(.clean(requestID: UUID(), previewID: scan.previewID, caches))
        await mac.client.close()
        try await waitUntilMain { mac.controller.activeSessionID == nil && mac.controller.care.cleanupRun == nil }
        await mac.controller.stopHosting()
    }
}
