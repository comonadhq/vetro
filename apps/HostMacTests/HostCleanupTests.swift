import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Cleanup Preview, Confirm, Cancel, and View-Only Tests")
@MainActor
struct HostCleanupTests {
    @Test(
        "Cleanup preview removes 0 files and confirm removes newest preview [control:host-cleanup-lifecycle]"
    )
    func previewListsAllowlistOnlyAndConfirmRemovesNewestPreviewOnly() async throws {
        let fixture = try makeTempHomeFixture()
        defer { fixture.cleanup() }

        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        let controller = try makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await startPairedCareSession(on: controller)

        let preview1Req = UUID()
        try await sendControl(.requestCarePreview(requestID: preview1Req, target: .cleanup), on: client)
        let preview1 = try await receiveCleanupPreview(on: client)

        #expect(preview1.requestID == preview1Req)
        #expect(preview1.entries.map(\.path) == [
            "~/Library/Caches/com.example.tool/big.cache",
            "~/Library/Logs/ExampleApp/run.log"
        ])
        #expect(preview1.totalBytes == 2048 + 512)
        #expect(preview1.skippedEntries.contains { $0.reason == .appleOwnedPath })
        #expect(preview1.skippedEntries.contains { $0.reason == .symlink })
        #expect(preview1.skippedEntries.contains { $0.reason == .permissionDenied })
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.logFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.documentFile.path))

        let extraCache = fixture.cachesDir.appendingPathComponent("com.example.tool/second.cache")
        try Data(repeating: 0x5A, count: 1024).write(to: extraCache)

        let preview2Req = UUID()
        try await sendControl(.requestCarePreview(requestID: preview2Req, target: .cleanup), on: client)
        let preview2 = try await receiveCleanupPreview(on: client)
        #expect(preview2.previewID != preview1.previewID)
        #expect(preview2.entries.count == 3)

        let staleConfirmReq = UUID()
        try await sendControl(
            .confirmCarePreview(requestID: staleConfirmReq, previewID: preview1.previewID, kind: .cleanup),
            on: client
        )
        let staleResult = try await receiveCareActionResult(on: client)
        #expect(staleResult.requestID == staleConfirmReq)
        #expect(staleResult.status == .refusedStalePreview)
        #expect(staleResult.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        let confirmReq = UUID()
        try await sendControl(
            .confirmCarePreview(requestID: confirmReq, previewID: preview2.previewID, kind: .cleanup),
            on: client
        )
        let confirmResult = try await receiveCareActionResult(on: client)
        #expect(confirmResult.requestID == confirmReq)
        #expect(confirmResult.status == .done)
        #expect(confirmResult.removedCount == 3)
        #expect(confirmResult.freedBytes == 2048 + 1024 + 512)

        try await assertStaleCancelRefused(previewID: preview2.previewID, on: client)
        #expect(!FileManager.default.fileExists(atPath: fixture.cacheFile.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.logFile.path))
        #expect(!FileManager.default.fileExists(atPath: extraCache.path))
        #expect(FileManager.default.fileExists(atPath: fixture.documentFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.appleCacheFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.containerCacheFile.path))

        let auditRaw = try String(contentsOf: auditLog.activeFileURL, encoding: .utf8)
        #expect(!auditRaw.contains("DO-NOT-LOG-SECRET-CACHE-BYTES"))
        #expect(auditLog.readEntries().count == 8)
        #expect(auditLog.readEntries().contains { $0.action == "cleanup_confirm" && $0.result == "started" })

        await client.close()
        await controller.stopHosting()
    }

    @Test("Cancel, view-only, forced view-only, and delete-time symlink swap remove 0 files and write audit entries")
    func cancelViewOnlyForcedViewOnlyAndSymlinkSwapRemoveNothing() async throws {
        let fixture = try makeTempHomeFixture()
        defer { fixture.cleanup() }

        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        let controller = try makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await startPairedCareSession(on: controller)

        try await sendControl(.requestCarePreview(requestID: UUID(), target: .cleanup), on: client)
        let preview = try await receiveCleanupPreview(on: client)

        let cancelReq = UUID()
        try await sendControl(
            .cancelCarePreview(requestID: cancelReq, previewID: preview.previewID, kind: .cleanup),
            on: client
        )
        let cancelResult = try await receiveCareActionResult(on: client)
        #expect(cancelResult.status == .cancelled)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        try await sendControl(.requestCarePreview(requestID: UUID(), target: .cleanup), on: client)
        let swapPreview = try await receiveCleanupPreview(on: client)
        try FileManager.default.removeItem(at: fixture.cacheFile)
        try FileManager.default.createSymbolicLink(at: fixture.cacheFile, withDestinationURL: fixture.documentFile)

        try await sendControl(
            .confirmCarePreview(requestID: UUID(), previewID: swapPreview.previewID, kind: .cleanup),
            on: client
        )
        let swapResult = try await receiveCareActionResult(on: client)
        #expect(swapResult.status == .partial)
        #expect(swapResult.removedCount == 1)
        #expect(swapResult.skippedEntries.contains { $0.reason == .symlink })
        #expect(FileManager.default.fileExists(atPath: fixture.documentFile.path))

        await controller.setViewOnly(true)
        let viewOnlyReq = UUID()
        try await sendControl(.requestCarePreview(requestID: viewOnlyReq, target: .cleanup), on: client)
        let viewOnlyResult = try await receiveCareActionResult(on: client)
        #expect(viewOnlyResult.requestID == viewOnlyReq)
        #expect(viewOnlyResult.status == .refusedViewOnly)

        await client.close()
        await controller.stopHosting()

        let forcedAuditLog = InMemoryCareAuditLog()
        let forcedController = try makeCareController(
            homeDir: fixture.homeDir,
            auditLog: forcedAuditLog,
            accessibilityTrusted: false
        )
        let forcedClient = try await startPairedCareSession(on: forcedController)
        try await sendControl(.requestCarePreview(requestID: UUID(), target: .cleanup), on: forcedClient)
        let forcedResult = try await receiveCareActionResult(on: forcedClient)
        #expect(forcedResult.status == .refusedViewOnly)
        #expect(forcedAuditLog.snapshot().count == 1)

        await forcedClient.close()
        await forcedController.stopHosting()
    }

    @Test("Cleanup preview enforces 60 KiB wire cap and 5-second walk time limit")
    func cleanupPreviewEnforcesWireCapAndWalkTimeLimit() throws {
        let tempHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-cap-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: tempHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempHome) }

        let longPrefix = String(repeating: "x", count: 240)
        let caches = tempHome.appendingPathComponent(
            "Library/Caches/com.example.big/\(longPrefix)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        for idx in 0 ..< 130 {
            let file = caches.appendingPathComponent("\(longPrefix)-\(idx).cache")
            try Data(repeating: 0x01, count: 10 + idx).write(to: file)
        }

        let cappedCleanup = HostCleanup(
            homeDirectoryPath: tempHome.path,
            auditLogDirectoryPath: tempHome.appendingPathComponent("audit").path,
            files: CareFiles()
        )
        let cappedOutcome = cappedCleanup.buildPreview(requestID: UUID(), sessionID: UUID())
        let encoded = try ControlMessage.carePreview(.cleanup(cappedOutcome.payload)).encode()
        #expect(encoded.count <= CareWireLimits.maxPayloadBytes)
        #expect(cappedOutcome.payload.omittedEntryCount > 0)
        #expect(cappedOutcome.payload.entries.first?.sizeBytes ?? 0 >= cappedOutcome.payload.entries.last?
            .sizeBytes ?? 0)

        let base = ContinuousClock.now
        let tick = Mutex<Int>(0)
        let timedCleanup = HostCleanup(
            homeDirectoryPath: tempHome.path,
            auditLogDirectoryPath: tempHome.appendingPathComponent("audit").path,
            files: CareFiles(),
            walkTimeLimit: .seconds(5),
            now: {
                let step = tick.withLock { current -> Int in
                    current += 1
                    return current
                }
                return step <= 2 ? base : base + .seconds(6)
            }
        )
        let timedOutcome = timedCleanup.buildPreview(requestID: UUID(), sessionID: UUID())
        #expect(timedOutcome.payload.didHitTimeLimit)
    }

    @Test("CareFiles remove refuses deletion when Library ancestor is swapped to a symlink")
    func careFilesRemoveRefusesSymlinkedLibraryAncestor() throws {
        let fm = FileManager.default
        let rawHome = fm.temporaryDirectory.appendingPathComponent("vetro-anc-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: rawHome, withIntermediateDirectories: true)
        let home = URL(fileURLWithPath: CareFiles.canonicalRealPath(rawHome.path), isDirectory: true)
        defer { try? fm.removeItem(at: home) }

        let decoyRoot = home.appendingPathComponent("DecoyLibrary/Caches/com.example", isDirectory: true)
        try fm.createDirectory(at: decoyRoot, withIntermediateDirectories: true)
        let decoyFile = decoyRoot.appendingPathComponent("victim.txt")
        try Data("must stay".utf8).write(to: decoyFile)

        let symlinkLibrary = home.appendingPathComponent("Library")
        try fm.createSymbolicLink(at: symlinkLibrary, withDestinationURL: home.appendingPathComponent("DecoyLibrary"))

        let targetPath = home.appendingPathComponent("Library/Caches/com.example/victim.txt").path
        let rootPath = home.appendingPathComponent("Library/Caches").path
        let result = CareFiles().remove(at: targetPath, withinRoot: rootPath)

        var deniedAsSymlink = false
        if case let .failure(error) = result, error.reason == .symlink {
            deniedAsSymlink = true
        }
        #expect(deniedAsSymlink)
        #expect(fm.fileExists(atPath: decoyFile.path))
    }

    @Test("Restoring input after view-only cannot revive a previously authorized confirm")
    func restoringInputCannotReviveRevokedConfirm() throws {
        let fixture = try makeTempHomeFixture()
        defer { fixture.cleanup() }

        let sessionID = UUID()
        let gate = HostCareAuthorityGate()
        gate.arm(sessionID: sessionID)
        let cleanup = HostCleanup(
            homeDirectoryPath: fixture.homeDir.path,
            auditLogDirectoryPath: fixture.auditDir.path,
            files: CareFiles()
        )
        let preview = cleanup.buildPreview(requestID: UUID(), sessionID: sessionID)
        guard case let .cleanup(targets) = preview.preview.kind else {
            Issue.record("Expected cleanup targets")
            return
        }

        let grant = try #require(gate.captureConfirmGrant(for: sessionID))
        gate.disarm(ifMatching: sessionID)
        gate.arm(sessionID: sessionID)

        let outcome = cleanup.confirm(
            targets: targets,
            requestID: UUID(),
            previewID: preview.payload.previewID,
            authorizeMutation: { mutation in
                gate.performAuthorizedMutation(grant, mutation)
            }
        )
        #expect(outcome.result.status == .refusedViewOnly)
        #expect(outcome.result.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))
    }

    @Test("Unwritable audit directory blocks cleanup confirm before deleting any file")
    func unwritableAuditLogBlocksCleanupConfirm() async throws {
        let fixture = try makeTempHomeFixture()
        defer { fixture.cleanup() }

        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        let controller = try makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await startPairedCareSession(on: controller)

        try await sendControl(.requestCarePreview(requestID: UUID(), target: .cleanup), on: client)
        let preview = try await receiveCleanupPreview(on: client)
        try await waitUntilMain { auditLog.readEntries().count == 2 }

        try FileManager.default.removeItem(at: fixture.auditDir)
        try Data("not-a-directory".utf8).write(to: fixture.auditDir)

        try await sendControl(
            .confirmCarePreview(requestID: UUID(), previewID: preview.previewID, kind: .cleanup),
            on: client
        )
        let confirmResult = try await receiveCareActionResult(on: client)
        #expect(confirmResult.status == .failed)
        #expect(confirmResult.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        await client.close()
        await controller.stopHosting()
    }

    @Test("Pre-handshake care command before hello is rejected and writes one refused_not_ready audit entry")
    func preHandshakeCareCommandWritesAuditEntry() async throws {
        let fixture = try makeTempHomeFixture()
        defer { fixture.cleanup() }

        let auditLog = InMemoryCareAuditLog()
        let controller = try makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        try await controller.startHosting(port: 0)
        let listeningPort = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")

        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: listeningPort,
            hostPublicKey: hostPublicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Early iPhone"
        )
        let reqID = UUID()
        try await sendControl(.requestCarePreview(requestID: reqID, target: .cleanup), on: client)

        let deadline = ContinuousClock.now + .seconds(2)
        while auditLog.snapshot().isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let entries = auditLog.snapshot()
        #expect(entries.count == 1)
        #expect(entries.first?.requestID == reqID.uuidString)
        #expect(entries.first?.result == "refused_not_ready")
        #expect(entries.first?.action == "cleanup_preview")
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        await client.close()
        await controller.stopHosting()
    }
}

extension HostCleanupTests {
    @Test("Toggling view-only and restoring input during audit preflight cannot revive consumed confirm")
    func viewOnlyToggleDuringAuditPreflightCannotReviveConfirm() async throws {
        let fixture = try makeTempHomeFixture()
        defer { fixture.cleanup() }
        let gatedAudit = GatedPreflightAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try makeCareController(homeDir: fixture.homeDir, auditLog: gatedAudit)
        let client = try await startPairedCareSession(on: controller)

        let previewReq = UUID()
        try await sendControl(.requestCarePreview(requestID: previewReq, target: .cleanup), on: client)
        let preview = try await receiveCleanupPreview(on: client)

        let confirmReq = UUID()
        try await sendControl(
            .confirmCarePreview(requestID: confirmReq, previewID: preview.previewID, kind: .cleanup),
            on: client
        )
        let entered = await Task.detached { gatedAudit.waitUntilPreflightEntered() }.value
        #expect(entered)

        await controller.setViewOnly(true)
        await controller.setViewOnly(false)
        gatedAudit.releasePreflight()

        let result = try await receiveCareActionResult(on: client)
        #expect(result.requestID == confirmReq)
        #expect(result.status == .refusedViewOnly)
        #expect(result.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        await client.close()
        await controller.stopHosting()
    }

    @Test("Blocked audit rotation refuses cleanup confirm before deleting any file")
    func blockedAuditRotationRefusesConfirmBeforeDeletingFiles() async throws {
        let fixture = try makeTempHomeFixture()
        defer { fixture.cleanup() }
        let auditLog = HostAuditLog(directoryURL: fixture.auditDir, maxFileBytes: 4096)
        let controller = try makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await startPairedCareSession(on: controller)

        let previewReq = UUID()
        try await sendControl(.requestCarePreview(requestID: previewReq, target: .cleanup), on: client)
        let preview = try await receiveCleanupPreview(on: client)
        try await waitUntilMain { auditLog.readEntries().count == 2 }
        #expect(auditLog.readEntries().map(\.result) == ["started", "done"])

        try FileManager.default.createDirectory(at: auditLog.rotatedFileURL, withIntermediateDirectories: true)
        try Data("block".utf8).write(to: auditLog.rotatedFileURL.appendingPathComponent("blocker"))

        let confirmReq = UUID()
        try await sendControl(
            .confirmCarePreview(requestID: confirmReq, previewID: preview.previewID, kind: .cleanup),
            on: client
        )
        let result = try await receiveCareActionResult(on: client)
        #expect(result.requestID == confirmReq)
        #expect(result.status == .failed)
        #expect(result.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        await client.close()
        await controller.stopHosting()
    }

    @Test("Concurrent replacement before unlink is restored intact and refused by staged remove")
    func concurrentReplacementBeforeUnlinkIsRestoredAndNotDeleted() throws {
        let fixture = try makeTempHomeFixture()
        defer { fixture.cleanup() }
        let targetPath = CareFiles.canonicalRealPath(fixture.cacheFile.path)
        let rootPath = CareFiles.canonicalRealPath(fixture.cachesDir.path)
        let initialAttrs = try CareFiles().attributes(at: targetPath, withinRoot: rootPath).get()

        let stagedFiles = CareFiles(onBeforeRemoveUnlink: {
            let replacement = fixture.cacheFile.deletingLastPathComponent().appendingPathComponent("swap.tmp")
            try? Data("UNPREVIEWED-REPLACEMENT".utf8).write(to: replacement)
            _ = Darwin.rename(replacement.path, targetPath)
        })

        let result = stagedFiles.remove(
            at: targetPath,
            withinRoot: rootPath,
            expectedIdentity: initialAttrs.identity
        )
        if case let .failure(error) = result, error.reason == .disappeared {
        } else {
            Issue.record("Expected .failure(.disappeared), got \(result)")
        }
        #expect(try String(contentsOf: fixture.cacheFile, encoding: .utf8) == "UNPREVIEWED-REPLACEMENT")
        let remainingNames = try FileManager.default.contentsOfDirectory(
            atPath: fixture.cacheFile.deletingLastPathComponent().path
        )
        #expect(!remainingNames.contains { $0.hasPrefix(".vetro-care-stage-") })
    }
}

private extension HostCleanupTests {
    func makeTempHomeFixture() throws -> TempCleanupHomeFixture {
        try HostCleanupTestSupport.makeTempHomeFixture()
    }

    func makeCareController(
        homeDir: URL,
        auditLog: any CareAuditLogging,
        accessibilityTrusted: Bool = true
    ) throws -> HostSessionController {
        try HostCleanupTestSupport.makeCareController(
            homeDir: homeDir,
            auditLog: auditLog,
            accessibilityTrusted: accessibilityTrusted
        )
    }

    func startPairedCareSession(on controller: HostSessionController) async throws -> ClientQuicTransport {
        try await HostCleanupTestSupport.startPairedCareSession(on: controller)
    }

    func assertStaleCancelRefused(previewID: UUID, on client: ClientQuicTransport) async throws {
        try await HostCleanupTestSupport.assertStaleCancelRefused(previewID: previewID, on: client)
    }

    func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await HostCleanupTestSupport.sendControl(message, on: client)
    }

    func receiveCleanupPreview(on client: ClientQuicTransport) async throws -> CleanupPreviewPayload {
        try await HostCleanupTestSupport.receiveCleanupPreview(on: client)
    }

    func receiveCareActionResult(on client: ClientQuicTransport) async throws -> CareActionResult {
        try await HostCleanupTestSupport.receiveCareActionResult(on: client)
    }
}
