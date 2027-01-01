import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Clean Mac")
@MainActor
struct HostCleanMacTests: CleanupScanReading {
    @Test("A clean removes only the chosen items and reports the space [control:clean-only-chosen]")
    func cleanRemovesOnlyChosenItems() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        try mac.fixture.write("Library/Caches/org.new.tool/after.bin", bytes: 4096)
        mac.fixture.system.change { $0.disk.available = 130_000_000 }

        let result = try await mac.clean(scan, [
            .cachesAndLogs: ["~/Library/Caches/com.example.tool"],
            .packageCaches: ["~/.npm/_cacache"]
        ])

        #expect(result.end == .finished)
        #expect(result.groups.map(\.kind) == [.cachesAndLogs, .packageCaches])
        #expect(result.groups.allSatisfy { $0.removedCount == 1 && $0.removedBytes == 8192 && $0.kept.isEmpty })
        #expect(result.diskBefore.availableBytes == 130_000_000)
        #expect(!mac.fixture.exists("Library/Caches/com.example.tool"))
        #expect(!mac.fixture.exists(".npm/_cacache"))
        for path in ["Library/Caches/org.new.tool/after.bin", "Library/Logs/ExampleApp", "Library/Caches/Homebrew"] {
            #expect(mac.fixture.exists(path))
        }
        for path in CleanMacFixture.neverOffered {
            #expect(mac.fixture.exists(path), "\(path)")
        }
        await mac.end()
    }

    @Test("Installers, large files and unknown caches go to the Trash and free no space [control:clean-to-trash]")
    func personalFilesGoToTheTrash() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        let result = try await mac.clean(scan, [
            .trash: ["~/.Trash/Old Report"],
            .oldInstallers: ["~/Downloads/Old Tool.dmg"],
            .largeFiles: ["~/Documents/holiday.mov"],
            .otherCaches: ["~/Library/Caches/cloud-drive"]
        ])

        #expect(result.groups.map(\.removedCount) == [1, 1, 1, 1])
        #expect(!mac.fixture.exists(".Trash/Old Report"))
        #expect(mac.fixture.exists(".Trash/Old Tool.dmg"))
        #expect(mac.fixture.exists(".Trash/holiday.mov"))
        #expect(!mac.fixture.exists("Documents/holiday.mov"))
        #expect(mac.fixture.exists(".Trash/cloud-drive/deep/item.bin"))
        #expect(!mac.fixture.exists("Library/Caches/cloud-drive"))
        let records = mac.records(of: "cleanup_confirm").filter { $0.result == "done" }
        #expect(records.map(\.freedBytes) == [8192, 0, 0, 0])
        await mac.end()
    }

    @Test("Only a closed simulator goes, and Apple's own tool removes it [control:clean-simulators]")
    func onlyClosedSimulatorsGo() async throws {
        let mac = try await CleanMacSession.start()
        let path = "~/" + CleanMacFixture.devices + CleanMacFixture.shutDownSimulator.uuidString
        let scan = try await mac.scan()
        setSimulator(CleanMacFixture.shutDownSimulator, isShutDown: false, in: mac.fixture)
        let refused = try await mac.clean(scan, [.simulators: [path]])
        #expect(refused.groups.first?.kept.map(\.reason) == [.inUse])
        #expect(mac.fixture.system.deletedSimulators.isEmpty)

        setSimulator(CleanMacFixture.shutDownSimulator, isShutDown: true, in: mac.fixture)
        let result = try await mac.clean(mac.scan(), [.simulators: [path]])
        #expect(result.groups.first?.removedCount == 1)
        #expect(mac.fixture.system.deletedSimulators == [CleanMacFixture.shutDownSimulator])
        await mac.end()
    }

    private func setSimulator(_ id: UUID, isShutDown: Bool, in fixture: CleanMacFixture) {
        fixture.system.change { state in
            state.simulators = state.simulators.map {
                $0.id == id ? CleanupSimulator(id: id, name: $0.name, isShutDown: isShutDown, lastUse: nil) : $0
            }
        }
    }

    @Test("An app that opened after the scan keeps its cache")
    func openedAppKeepsItsCache() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        mac.fixture.system.change { $0.openApps.append(CleanupOpenApp(identifier: "com.example.tool")) }
        let result = try await mac.clean(scan, [.cachesAndLogs: ["~/Library/Caches/com.example.tool"]])

        #expect(result.groups.first?.removedCount == 0)
        #expect(result.groups.first?.kept.map(\.reason) == [.runningApp])
        #expect(mac.fixture.exists("Library/Caches/com.example.tool/deep/item.bin"))
        await mac.end()
    }

    @Test("An item that is already gone does not stay on the Mac [control:clean-gone]")
    func goneItemDoesNotStay() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        try FileManager.default.removeItem(at: mac.fixture.url(".Trash/Old Report"))
        let result = try await mac.clean(scan, [
            .cachesAndLogs: ["~/Library/Caches/com.example.tool"],
            .trash: ["~/.Trash/Old Report"]
        ])

        #expect(result.end == .finished)
        #expect(result.groups.map(\.removedCount) == [1, 0])
        #expect(result.groups.map(\.keptCount) == [0, 0])
        let denials = mac.records(of: "cleanup_confirm").last?.denials
        #expect(denials == [CareAuditDenial(path: "~/.Trash/Old Report", reason: "disappeared")])
        await mac.end()
    }

    @Test("A choice of an old scan or of an unknown item removes nothing [control:clean-newest-scan]")
    func oldScanIsRefused() async throws {
        let mac = try await CleanMacSession.start()
        let first = try await mac.scan()
        let second = try await mac.scan()
        let caches = try CleanupSelection([CleanupChoice(kind: .cachesAndLogs, itemIndexes: [0])])
        #expect(try await mac.refusal(of: caches, previewID: first.previewID) == .refusedStalePreview)

        let unknown = try CleanupSelection([CleanupChoice(kind: .cachesAndLogs, itemIndexes: [400])])
        #expect(try await mac.refusal(of: unknown, previewID: second.previewID) == .refusedStalePreview)
        #expect(mac.fixture.exists("Library/Caches/com.example.tool/deep/item.bin"))
        #expect(mac.records(of: "cleanup_confirm").map(\.result) == ["refused_stale_preview", "refused_stale_preview"])
        await mac.end()
    }

    @Test("A scan that is 10 minutes old removes nothing")
    func scanGetsOld() async throws {
        let elapsed = SharedDuration()
        let start = ContinuousClock.now
        let mac = try await CleanMacSession.start(clock: { start + elapsed.value })
        let scan = try await mac.scan()
        elapsed.set(.seconds(600))
        let caches = try CleanupSelection([CleanupChoice(kind: .cachesAndLogs, itemIndexes: [0])])
        #expect(try await mac.refusal(of: caches, previewID: scan.previewID) == .refusedStalePreview)
        await mac.end()
    }

    @Test("View-Only refuses a scan and a clean, and each refusal is in the log [control:clean-view-only]")
    func viewOnlyRefuses() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        await mac.controller.setViewOnly(true)
        let caches = try CleanupSelection([CleanupChoice(kind: .cachesAndLogs, itemIndexes: [0])])
        #expect(try await mac.refusal(of: caches, previewID: scan.previewID) == .refusedViewOnly)

        let requestID = UUID()
        try await mac.send(.scan(requestID: requestID))
        #expect(try await mac.next(for: requestID) == .refused(requestID: requestID, .refusedViewOnly))
        #expect(mac.fixture.exists("Library/Caches/com.example.tool/deep/item.bin"))
        #expect(mac.log.snapshot().suffix(2).map(\.result) == ["refused_view_only", "refused_view_only"])
        await mac.end()
    }

    @Test("When Accessibility goes away in the middle, the clean stops and says so [control:clean-lost-control]")
    func lostAccessibilityStopsTheClean() async throws {
        let access = CountdownAccessibility()
        let mac = try await CleanMacSession.start(accessibility: access)
        try mac.fixture.fill("Library/Caches/com.example.tool/many", count: 600) { _ in 1 }
        let scan = try await mac.scan()
        access.loseTrust(afterChecks: 8)
        let result = try await mac.clean(scan, [
            .cachesAndLogs: ["~/Library/Caches/com.example.tool"],
            .packageCaches: ["~/.npm/_cacache"]
        ])

        #expect(result.end == .lostControl)
        #expect(result.groups.map(\.kind) == [.cachesAndLogs])
        #expect(result.groups.first?.kept.map(\.reason) == [.interrupted])
        #expect(mac.fixture.exists("Library/Caches/com.example.tool"))
        #expect(mac.fixture.exists(".npm/_cacache"))
        await mac.end()
    }

    @Test("Stop during a scan keeps the finished groups, and a clean then works [control:clean-stop]")
    func stopKeepsAUsefulScan() async throws {
        let mac = try await CleanMacSession.start()
        let didReachSimulators = Mutex(false)
        let goOn = DispatchSemaphore(value: 0)
        mac.fixture.system.change { state in
            state.beforeSimulators = {
                didReachSimulators.withLock { $0 = true }
                _ = goOn.wait(timeout: .now() + 30)
            }
        }
        let requestID = UUID()
        try await mac.send(.scan(requestID: requestID))
        try await waitUntilMain(timeout: .seconds(20)) { didReachSimulators.withLock { $0 } }
        try await mac.send(.stop(requestID: requestID))
        try await waitUntilMain(timeout: .seconds(20)) { mac.controller.care.cleanupRun?.stop.reason == .person }
        goOn.signal()

        let scan = try await mac.receiveScan(requestID: requestID)
        #expect(scan.groups.map(\.kind) == [
            .cachesAndLogs, .buildData, .packageCaches, .deviceSupport, .simulators
        ])
        let result = try await mac.clean(scan, [.cachesAndLogs: ["~/Library/Caches/com.example.tool"]])
        #expect(result.end == .finished)
        #expect(!mac.fixture.exists("Library/Caches/com.example.tool"))
        await mac.end()
    }

    @Test("Cancel drops the scan, so a later choice removes nothing [control:clean-cancel]")
    func cancelDropsTheScan() async throws {
        let mac = try await CleanMacSession.start()
        let scan = try await mac.scan()
        try await mac.send(.cancel(requestID: scan.requestID))
        let caches = try CleanupSelection([CleanupChoice(kind: .cachesAndLogs, itemIndexes: [0])])
        #expect(try await mac.refusal(of: caches, previewID: scan.previewID) == .refusedStalePreview)
        #expect(mac.records(of: "cleanup_cancel").map(\.result) == ["cancelled"])
        await mac.end()
    }

    @Test("The log names the device, the paths and the result, and no content of a file [control:clean-audit]")
    func logHasPathsAndNoContent() async throws {
        let fixture = try CleanMacFixture()
        let log = HostAuditLog(directoryURL: fixture.auditDirectory)
        let mac = try await CleanMacSession.start(fixture: fixture, auditLog: log)
        let scan = try await mac.scan()
        _ = try await mac.clean(scan, [
            .cachesAndLogs: ["~/Library/Caches/com.example.tool"],
            .buildData: ["~/" + CleanMacFixture.project]
        ])

        let entries = log.readEntries()
        #expect(entries.map(\.action) == ["cleanup_preview", "cleanup_preview"]
            + Array(repeating: "cleanup_confirm", count: 4))
        #expect(entries.map(\.result) == ["started", "done", "started", "done", "started", "done"])
        #expect(entries.map(\.paths).suffix(2) == [["~/" + CleanMacFixture.project], ["~/" + CleanMacFixture.project]])
        #expect(entries.allSatisfy { $0.deviceName == "Alex iPhone" && $0.peerKeyFingerprint.hasPrefix("sha256:") })
        let raw = try String(contentsOf: log.activeFileURL, encoding: .utf8)
        #expect(!raw.contains(CleanMacFixture.secret))
        await mac.end()
    }

    @Test("When the log takes no entry, nothing goes [control:clean-audit-first]")
    func noLogNoRemoval() async throws {
        let fixture = try CleanMacFixture()
        let log = HostAuditLog(directoryURL: fixture.auditDirectory)
        let mac = try await CleanMacSession.start(fixture: fixture, auditLog: log)
        let scan = try await mac.scan()
        try await waitUntilMain { log.readEntries().count == 2 }
        try FileManager.default.removeItem(at: fixture.auditDirectory)
        try Data("not a folder".utf8).write(to: fixture.auditDirectory)
        let result = try await mac.clean(scan, [.cachesAndLogs: ["~/Library/Caches/com.example.tool"]])

        #expect(result.end == .auditFailed)
        #expect(result.groups.isEmpty)
        #expect(fixture.exists("Library/Caches/com.example.tool/deep/item.bin"))
        await mac.end()
    }

    @Test("An older phone gets a clear refusal and keeps its Session")
    func olderPhoneGetsARefusal() async throws {
        let mac = try await CleanMacSession.start()
        let requestID = UUID()
        let request = ControlMessage.requestCarePreview(requestID: requestID, target: .cleanup)
        try await mac.client.sendFrame(WireFrame(channel: .control, payload: request.encode()))
        let result = try await mac.receive { message in
            if case let .careActionResult(result) = message { result } else { nil }
        }
        #expect(result.requestID == requestID)
        #expect(result.status == .refusedPolicy)
        #expect(mac.controller.activeSessionID != nil)
        await mac.end()
    }
}
