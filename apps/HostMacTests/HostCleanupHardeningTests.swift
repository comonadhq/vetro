import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import Testing
@testable import VetroHost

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
        let recoveredName = try #require(entries.first { $0.contains(".vetro-recovered-") })
        let recoveredURL = parentURL.appendingPathComponent(recoveredName)
        #expect(try Data(contentsOf: recoveredURL) == unapprovedData)

        let recoveryDenial = try #require(outcome.denials.first { $0.reason == "rollback_recovered" })
        #expect(recoveryDenial.path == CareFiles.canonicalRealPath(recoveredURL.path))
    }
}
