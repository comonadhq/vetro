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
            .confirmCarePreview(requestID: staleConfirmReq, previewID: preview1.previewID),
            on: client
        )
        let staleResult = try await receiveCareActionResult(on: client)
        #expect(staleResult.requestID == staleConfirmReq)
        #expect(staleResult.status == .refusedStalePreview)
        #expect(staleResult.removedCount == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        let confirmReq = UUID()
        try await sendControl(
            .confirmCarePreview(requestID: confirmReq, previewID: preview2.previewID),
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
        #expect(auditLog.readEntries().count == 5)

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
        try await sendControl(.cancelCarePreview(requestID: cancelReq, previewID: preview.previewID), on: client)
        let cancelResult = try await receiveCareActionResult(on: client)
        #expect(cancelResult.status == .cancelled)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        try await sendControl(.requestCarePreview(requestID: UUID(), target: .cleanup), on: client)
        let swapPreview = try await receiveCleanupPreview(on: client)
        try FileManager.default.removeItem(at: fixture.cacheFile)
        try FileManager.default.createSymbolicLink(at: fixture.cacheFile, withDestinationURL: fixture.documentFile)

        try await sendControl(.confirmCarePreview(requestID: UUID(), previewID: swapPreview.previewID), on: client)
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

        let caches = tempHome.appendingPathComponent("Library/Caches/com.example.big", isDirectory: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        let longPrefix = String(repeating: "x", count: 160)
        for idx in 0 ..< 420 {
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
        if case .failure(.symlink) = result {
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

        let blockedAuditPath = fixture.homeDir.appendingPathComponent("blocked-audit-file")
        try Data("not-a-directory".utf8).write(to: blockedAuditPath)
        let auditLog = HostAuditLog(directoryURL: blockedAuditPath)
        let controller = try makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await startPairedCareSession(on: controller)

        try await sendControl(.requestCarePreview(requestID: UUID(), target: .cleanup), on: client)
        let preview = try await receiveCleanupPreview(on: client)

        try await sendControl(.confirmCarePreview(requestID: UUID(), previewID: preview.previewID), on: client)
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

private struct TempCleanupHomeFixture {
    let homeDir: URL
    let cachesDir: URL
    let logsDir: URL
    let auditDir: URL
    let cacheFile: URL
    let logFile: URL
    let documentFile: URL
    let appleCacheFile: URL
    let containerCacheFile: URL
    let lockedDir: URL

    func cleanup() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path)
        try? FileManager.default.removeItem(at: homeDir)
    }
}

private extension HostCleanupTests {
    func makeTempHomeFixture() throws -> TempCleanupHomeFixture {
        let fm = FileManager.default
        let homeDir = fm.temporaryDirectory
            .appendingPathComponent("vetro-clean-home-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        let cachesDir = homeDir.appendingPathComponent("Library/Caches", isDirectory: true)
        let logsDir = homeDir.appendingPathComponent("Library/Logs", isDirectory: true)
        let auditDir = homeDir.appendingPathComponent(
            "Library/Application Support/uk.co.comonad.vetro.host/care-audit",
            isDirectory: true
        )
        let docsDir = homeDir.appendingPathComponent("Documents", isDirectory: true)
        let appleDir = cachesDir.appendingPathComponent("com.apple.Safari", isDirectory: true)
        let containerDir = homeDir.appendingPathComponent(
            "Library/Containers/com.example/Data/Library/Caches",
            isDirectory: true
        )
        let toolCacheDir = cachesDir.appendingPathComponent("com.example.tool", isDirectory: true)
        let appLogDir = logsDir.appendingPathComponent("ExampleApp", isDirectory: true)
        let lockedDir = cachesDir.appendingPathComponent("com.example.locked", isDirectory: true)

        for dir in [cachesDir, logsDir, auditDir, docsDir, appleDir, containerDir, toolCacheDir, appLogDir, lockedDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let cacheFile = toolCacheDir.appendingPathComponent("big.cache")
        var secretPayload = Data("DO-NOT-LOG-SECRET-CACHE-BYTES".utf8)
        secretPayload.append(Data(repeating: 0x2A, count: 2048 - secretPayload.count))
        try secretPayload.write(to: cacheFile)

        let logFile = appLogDir.appendingPathComponent("run.log")
        try Data(repeating: 0x41, count: 512).write(to: logFile)

        let documentFile = docsDir.appendingPathComponent("important.txt")
        try Data("user document".utf8).write(to: documentFile)

        let appleCacheFile = appleDir.appendingPathComponent("safari.db")
        try Data("apple cache".utf8).write(to: appleCacheFile)

        let containerCacheFile = containerDir.appendingPathComponent("container.cache")
        try Data("container".utf8).write(to: containerCacheFile)

        let symlinkInCaches = toolCacheDir.appendingPathComponent("escape.link")
        try fm.createSymbolicLink(at: symlinkInCaches, withDestinationURL: documentFile)

        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedDir.path)

        return TempCleanupHomeFixture(
            homeDir: homeDir,
            cachesDir: cachesDir,
            logsDir: logsDir,
            auditDir: auditDir,
            cacheFile: cacheFile,
            logFile: logFile,
            documentFile: documentFile,
            appleCacheFile: appleCacheFile,
            containerCacheFile: containerCacheFile,
            lockedDir: lockedDir
        )
    }

    func makeCareController(
        homeDir: URL,
        auditLog: any CareAuditLogging,
        accessibilityTrusted: Bool = true
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Main", width: 1920, height: 1080, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: accessibilityTrusted),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            careServices: HostCareServices(
                homeDirectoryPath: homeDir.path,
                allowedApplicationRoots: [homeDir.appendingPathComponent("Applications").path],
                filePort: CareFiles(trashDirectoryOverride: homeDir.appendingPathComponent(".Trash")),
                runningAppsPort: StubRunningApplicationsPort(),
                auditLog: auditLog
            )
        )
    }

    func startPairedCareSession(on controller: HostSessionController) async throws -> ClientQuicTransport {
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
            clientName: "Alex iPhone"
        )
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        return client
    }

    func assertStaleCancelRefused(previewID: UUID, on client: ClientQuicTransport) async throws {
        let req = UUID()
        try await sendControl(.cancelCarePreview(requestID: req, previewID: previewID), on: client)
        let result = try await receiveCareActionResult(on: client)
        #expect(result.requestID == req)
        #expect(result.status == .refusedStalePreview)
    }

    func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func receiveCleanupPreview(on client: ClientQuicTransport) async throws -> CleanupPreviewPayload {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .carePreview(.cleanup(payload)) = try? ControlMessage.decode(frame.payload) {
                return payload
            }
        }
        Issue.record("Timed out waiting for cleanup preview")
        return try CleanupPreviewPayload(
            requestID: UUID(),
            previewID: UUID(),
            entries: [],
            skippedEntries: [],
            totalBytes: 0,
            omittedEntryCount: 0,
            omittedSkippedCount: 0,
            didHitTimeLimit: false
        )
    }

    func receiveCareActionResult(on client: ClientQuicTransport) async throws -> CareActionResult {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .careActionResult(result) = try? ControlMessage.decode(frame.payload) {
                return result
            }
        }
        Issue.record("Timed out waiting for careActionResult")
        return try CareActionResult(requestID: UUID(), previewID: nil, action: .cleanupConfirm, status: .failed)
    }
}
