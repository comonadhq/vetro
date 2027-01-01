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

    @Test("A phone in View-Only cannot push the record of a removal out of the log [control:clean-log-keeps-removals]")
    func refusalsKeepTheRecordOfARemoval() async throws {
        let fixture = try CleanMacFixture()
        let removals = HostAuditLog(directoryURL: fixture.auditDirectory, maxFileBytes: 32768)
        let requests = HostAuditLog(directoryURL: fixture.home.appending(path: "requests"), maxFileBytes: 32768)
        let mac = try await CleanMacSession.start(fixture: fixture, auditLog: removals, requestAuditLog: requests)
        _ = try await mac.clean(mac.scan(), [.cachesAndLogs: ["~/Library/Caches/com.example.tool"]])
        let recordOfTheRemoval = removals.readEntries().filter { $0.action == "cleanup_confirm" }.map(\.result)

        await mac.controller.setViewOnly(true)
        for _ in 0 ..< 160 {
            let refused = ControlMessage.confirmCarePreview(requestID: UUID(), previewID: UUID())
            try await mac.client.sendFrame(WireFrame(channel: .control, payload: refused.encode()))
            let status = try await mac.receive { message -> CareActionStatus? in
                if case let .careActionResult(result) = message { result.status } else { nil }
            }
            #expect(status == .refusedViewOnly)
        }

        #expect(recordOfTheRemoval == ["started", "done"])
        #expect(removals.readEntries().map(\.action) == ["cleanup_confirm", "cleanup_confirm"])
        #expect(requests.readEntries().last?.result == "refused_view_only")
        #expect(requests.readEntries().count < 160, "The refusals must push the oldest ones out of their own log")
        await mac.end()
    }

    @Test("A second scan replaces the first one, and the first scan sends no list that a person can confirm")
    func secondScanReplacesTheFirst() async throws {
        let mac = try await CleanMacSession.start()
        let first = UUID()
        let second = UUID()
        let goOn = DispatchSemaphore(value: 0)
        mac.fixture.system.change { $0.beforeSimulators = { _ = goOn.wait(timeout: .now() + 30) } }
        try await mac.send(.scan(requestID: first))
        try await waitUntilMain { mac.controller.care.cleanupRun?.requestID == first }
        let firstRun = try #require(mac.controller.care.cleanupRun)
        try await mac.send(.scan(requestID: second))
        try await waitUntilMain { mac.controller.care.cleanupRun?.requestID == second }
        #expect(firstRun.stop.isRaised)
        mac.fixture.system.change { $0.beforeSimulators = {} }
        goOn.signal()
        let scan = try await mac.receiveScan(requestID: second)
        #expect(scan.groups.map(\.kind) == CleanupGroupKind.allCases)
        #expect(mac.controller.care.previewLedger.latestPreview(of: .freeUpSpace)?.previewID == scan.previewID)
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
        let found = targets(of: .simulators, in: fixture)
        let system = fixture.system
        let remover = CleanupRemover(scanner: fixture.scanner(now: {
            system.change { state in
                state.simulators = state.simulators.map {
                    CleanupSimulator(id: $0.id, name: $0.name, isShutDown: false, lastUse: nil)
                }
            }
            return ContinuousClock.now
        }))
        let end = try remover.remove(#require(found.first), inStep: Self.runs)
        #expect(end == .kept(.inUse))
        #expect(system.deletedSimulators.isEmpty)
    }

    @Test("A simulator that Apple's tool did not delete is not counted")
    func failedDeleteIsNotCounted() throws {
        let fixture = try CleanMacFixture()
        let simulator = try #require(targets(of: .simulators, in: fixture).first)
        fixture.system.change { $0.keepsSimulators = true }
        let end = CleanupRemover(scanner: fixture.scanner()).remove(simulator, inStep: Self.runs)
        #expect(end == .kept(.removalFailed))
    }

    @Test("A folder that the Mac cannot read again in time stays")
    func unreadFolderStaysAfterTheScan() throws {
        let fixture = try CleanMacFixture()
        let folder = try #require(targets(of: .buildData, in: fixture).first)
        let start = ContinuousClock.now
        let calls = Mutex(0)
        let remover = CleanupRemover(scanner: fixture.scanner(now: {
            start + .seconds(calls.withLock { count in
                count += 1
                return count > 1 ? 3600 : 0
            })
        }))
        #expect(remover.remove(folder, inStep: Self.runs) == .kept(.walkTimedOut))
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("After a lost right, the Mac does not touch the next item")
    func lostRightEndsTheGroup() async throws {
        let fixture = try CleanMacFixture()
        let group = CleanupChosenGroup(kind: .buildData, targets: targets(of: .buildData, in: fixture))
        #expect(group.targets.count == 2)
        var ended = 0
        for await step in CleanupRemover(scanner: fixture.scanner()).steps(for: group, inStep: { _ in false }) {
            if case .ended = step {
                ended += 1
            }
        }
        #expect(ended == 1)
    }

    @Test("Stop directly before the delete keeps the simulator and names the person")
    func stopKeepsTheNextItem() async throws {
        let mac = try await CleanMacSession.start()
        let isAtDelete = Mutex(false)
        let goOn = DispatchSemaphore(value: 0)
        mac.fixture.system.change { state in
            state.beforeDelete = {
                isAtDelete.withLock { $0 = true }
                _ = goOn.wait(timeout: .now() + 30)
            }
        }
        let scan = try await mac.scan()
        let simulators = try CleanupSelection([CleanupChoice(kind: .simulators, itemIndexes: [0])])
        let requestID = UUID()
        try await mac.send(.clean(requestID: requestID, previewID: scan.previewID, simulators))
        try await waitUntilMain(timeout: .seconds(20)) { isAtDelete.withLock { $0 } }
        try await mac.send(.stop(requestID: requestID))
        try await waitUntilMain(timeout: .seconds(20)) { mac.controller.care.cleanupRun?.stop.reason == .person }
        goOn.signal()
        guard case let .result(_, result) = try await mac.next(for: requestID) else {
            Issue.record("Expected a result")
            return
        }
        #expect(result.end == .stoppedByPerson)
        #expect(mac.fixture.system.deletedSimulators.isEmpty)
        await mac.end()
    }

    @Test("A right that is gone at the moment of the delete stops the clean")
    func revokedGrantStopsTheDelete() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        let gate = mac.controller.care.authorityGate
        mac.fixture.system.change { $0.beforeDelete = { gate.disarm(ifMatching: nil, reason: .refusedViewOnly) } }
        let path = "~/" + CleanMacFixture.devices + CleanMacFixture.shutDownSimulator.uuidString
        let result = try await mac.clean(scan, [.simulators: [path]])
        #expect(result.end == .lostControl)
        #expect(mac.fixture.system.deletedSimulators.isEmpty)
        await mac.end()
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
        for index in 0 ..< 200 {
            try mac.fixture.write("Library/Caches/com.example.tool/many/\(index)/file", bytes: 4096)
        }
        let scan = try await mac.scan()
        let moved = try await mac.progress(scan, [.largeFiles: ["~/Documents/holiday.mov"]])
        #expect(moved.map(\.doneItems) == [0, 1] && moved.allSatisfy { $0.kind == .largeFiles && $0.removedBytes == 0 })
        let second = try await mac.scan()
        let freed = try await mac.progress(second, [.cachesAndLogs: ["~/Library/Caches/com.example.tool"]])
        #expect(freed.last?.removedBytes == 8192 + 200 * 4096)
        let start = try CleanupProgress(kind: .cachesAndLogs, doneItems: 0, totalItems: 1, removedBytes: 0)
        #expect(freed.first == start && freed.allSatisfy { $0.kind == .cachesAndLogs })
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
            fingerprint: 1,
            contentsFingerprint: 1,
            simulatorID: nil
        )
        var tally = CleanupGroupTally(CleanupChosenGroup(kind: .cachesAndLogs, targets: [target, target, target]))
        tally.note(.ended(target, .removed(bytes: 5)))
        tally.note(.ended(target, .interrupted(removedBytes: 1)))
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
        mac.fixture.system.change { $0.beforeDelete = { _ = goOn.wait(timeout: .now() + 30) } }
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
