import CapturePipeline
import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

private final class ThreadRecordingCareAuditLog: CareAuditLogging {
    let protectedDirectoryPath: String
    let sawMainThreadOnRecord = Mutex(false)
    let sawMainThreadOnReserve = Mutex(false)
    let recordCount = Mutex(0)
    let reserveCount = Mutex(0)

    init(protectedDirectoryPath: String) {
        self.protectedDirectoryPath = protectedDirectoryPath
    }

    func reserveForRead(_: CareAuditAttempt) -> CareAuditReservationToken? {
        if Thread.isMainThread { sawMainThreadOnReserve.withLock { $0 = true } }
        return CareAuditReservationToken()
    }

    func reserveForConfirm(_: CareAuditAttempt) -> CareAuditReservationToken? {
        if Thread.isMainThread { sawMainThreadOnReserve.withLock { $0 = true } }
        reserveCount.withLock { $0 += 1 }
        return CareAuditReservationToken()
    }

    @discardableResult
    func completeConfirm(_: CareAuditAttempt, reservation _: CareAuditReservationToken) -> Bool {
        if Thread.isMainThread { sawMainThreadOnRecord.withLock { $0 = true } }
        recordCount.withLock { $0 += 1 }
        return true
    }

    @discardableResult
    func record(_: CareAuditAttempt) -> Bool {
        if Thread.isMainThread { sawMainThreadOnRecord.withLock { $0 = true } }
        recordCount.withLock { $0 += 1 }
        return true
    }
}

extension HostCleanupTests {
    @Test("Failed RENAME_EXCL restore moves an unapproved staged file to a visible recovery path and audits it")
    func failedRenameExclRestoreMovesUnapprovedFileToVisibleRecoveryPathAndAuditsIt() throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let targetURL = fixture.cacheFile
        let targetPath = CareFiles.canonicalRealPath(targetURL.path)
        let parentURL = targetURL.deletingLastPathComponent()
        let unapprovedData = Data("unapproved-replacement".utf8)
        let competitorData = Data("concurrent-competitor".utf8)

        let files = CareFiles(
            onBeforeRemoveUnlink: {
                let swapURL = parentURL.appendingPathComponent("swap-\(UUID().uuidString).tmp")
                try? unapprovedData.write(to: swapURL)
                _ = Darwin.rename(swapURL.path, targetPath)
            },
            onBeforeStageRestore: {
                try? competitorData.write(to: URL(fileURLWithPath: targetPath))
            }
        )
        let cleanup = HostCleanup(
            homeDirectoryPath: fixture.homeDir.path,
            auditLogDirectoryPath: fixture.auditDir.path,
            files: files
        )
        let preview = cleanup.buildPreview(requestID: UUID(), sessionID: UUID())
        guard case let .cleanup(allTargets) = preview.preview.kind else {
            Issue.record("Expected cleanup targets")
            return
        }
        let targets = allTargets.filter { $0.canonicalPath == targetPath }
        #expect(targets.count == 1)
        let outcome = cleanup.confirm(
            targets: targets,
            requestID: UUID(),
            previewID: preview.preview.previewID
        )

        #expect(outcome.result.removedCount == 0)
        #expect(try Data(contentsOf: URL(fileURLWithPath: targetPath)) == competitorData)

        let entries = try FileManager.default.contentsOfDirectory(atPath: parentURL.path)
        #expect(!entries.contains { $0.hasPrefix(".vetro-care-stage-") })
        let recoveredName = try #require(entries.first { $0.hasPrefix("vetro-recovered-") })
        let recoveredURL = parentURL.appendingPathComponent(recoveredName)
        #expect(try Data(contentsOf: recoveredURL) == unapprovedData)

        let recoveryDenial = try #require(outcome.denials.first { $0.reason == "rollback_recovered" })
        let expectedDisplay = CarePathNormalizer.displayPath(
            for: CareFiles.canonicalRealPath(recoveredURL.path),
            homeDirectoryPath: CareFiles.canonicalRealPath(fixture.homeDir.path)
        )
        #expect(recoveryDenial.path == expectedDisplay)
    }

    @Test("Care audit record and reserve run on a background serial worker off the main thread")
    func careAuditAppendsRunOffMainThread() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let spyAudit = ThreadRecordingCareAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: spyAudit)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)

        try await HostCleanupTestSupport.sendControl(
            .requestCarePreview(requestID: UUID(), target: .cleanup),
            on: client
        )
        let preview = try await HostCleanupTestSupport.receiveCleanupPreview(on: client)
        try await HostCleanupTestSupport.sendControl(
            .confirmCarePreview(requestID: UUID(), previewID: preview.previewID, kind: .cleanup),
            on: client
        )
        _ = try await HostCleanupTestSupport.receiveCareActionResult(on: client)

        #expect(spyAudit.recordCount.withLock { $0 } >= 2)
        #expect(spyAudit.reserveCount.withLock { $0 } == 1)
        #expect(spyAudit.sawMainThreadOnRecord.withLock { $0 } == false)
        #expect(spyAudit.sawMainThreadOnReserve.withLock { $0 } == false)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Rollback recovery uses a short visible name for dotfiles and near-NAME_MAX filenames")
    func rollbackRecoveryUsesShortVisibleNameForDotfileAndLongFilename() throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let parentURL = fixture.cachesDir.appendingPathComponent("com.example.names", isDirectory: true)
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

        let longDotName = "." + String(repeating: "a", count: 245) + ".tmp"
        let longDotURL = parentURL.appendingPathComponent(longDotName)
        try Data("orig".utf8).write(to: longDotURL)
        let targetPath = CareFiles.canonicalRealPath(longDotURL.path)
        let initialAttrs = try CareFiles().attributes(
            at: targetPath,
            withinRoot: CareFiles.canonicalRealPath(fixture.cachesDir.path)
        ).get()

        let unapproved = Data("swapped-long-dotfile".utf8)
        let competitor = Data("competitor".utf8)
        let files = CareFiles(
            onBeforeRemoveUnlink: {
                let swapURL = parentURL.appendingPathComponent("swap-\(UUID().uuidString)")
                try? unapproved.write(to: swapURL)
                _ = Darwin.rename(swapURL.path, targetPath)
            },
            onBeforeStageRestore: {
                try? competitor.write(to: URL(fileURLWithPath: targetPath))
            }
        )
        let result = files.remove(
            at: targetPath,
            withinRoot: CareFiles.canonicalRealPath(fixture.cachesDir.path),
            expectedIdentity: initialAttrs.identity
        )
        guard case let .failure(error) = result, let recoveryPath = error.recoveryPath else {
            Issue.record("Expected failure with recoveryPath, got \(result)")
            return
        }
        let recoveredName = URL(fileURLWithPath: recoveryPath).lastPathComponent
        #expect(!recoveredName.hasPrefix("."))
        #expect(recoveredName.utf8.count <= Int(NAME_MAX))
        #expect(try Data(contentsOf: URL(fileURLWithPath: recoveryPath)) == unapproved)
        let entries = try FileManager.default.contentsOfDirectory(atPath: parentURL.path)
        #expect(!entries.contains { $0.hasPrefix(".vetro-care-stage-") })
    }

    @Test("Parent directory moved outside allowed root before staging prevents deletion")
    func parentDirectoryMovedOutsideAllowedRootBeforeStagingPreventsDeletion() throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let fm = FileManager.default
        let movableDir = fixture.cachesDir.appendingPathComponent("com.example.movable", isDirectory: true)
        try fm.createDirectory(at: movableDir, withIntermediateDirectories: true)
        let victim = movableDir.appendingPathComponent("victim.cache")
        try Data("must-stay-intact".utf8).write(to: victim)

        let docsMoved = fixture.homeDir.appendingPathComponent("Documents/moved-cache-dir", isDirectory: true)
        let targetPath = CareFiles.canonicalRealPath(victim.path)
        let rootPath = CareFiles.canonicalRealPath(fixture.cachesDir.path)
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()

        let files = CareFiles(onBeforeRemoveUnlink: {
            try? FileManager.default.moveItem(at: movableDir, to: docsMoved)
        })
        let result = files.remove(at: targetPath, withinRoot: rootPath, expectedIdentity: initialAttrs.identity)
        if case let .failure(error) = result, error.reason == .outsideAllowlist {
        } else {
            Issue.record("Expected .failure(.outsideAllowlist), got \(result)")
        }
        #expect(fm.fileExists(atPath: docsMoved.appendingPathComponent("victim.cache").path))
    }
}
