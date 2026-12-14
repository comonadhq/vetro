import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters
@testable import VetroHost

private final class GatedCareAuditLog: CareAuditLogging {
    let protectedDirectoryPath: String
    private let inner: InMemoryCareAuditLog
    private let state = Mutex<GateState>(GateState())
    private let releaseSemaphore = DispatchSemaphore(value: 0)

    private struct GateState {
        var gateAction: CareActionKind?
        var gateReserve = false
        var failCompleteConfirm = false
        var failRecord = false
        var didEnter = false
    }

    init(protectedDirectoryPath: String) {
        self.protectedDirectoryPath = protectedDirectoryPath
        inner = InMemoryCareAuditLog(protectedDirectoryPath: protectedDirectoryPath)
    }

    func armRecordGate(for action: CareActionKind) {
        state.withLock {
            $0.gateAction = action
            $0.didEnter = false
        }
    }

    func armFailRecord(_ shouldFail: Bool) {
        state.withLock { $0.failRecord = shouldFail }
    }

    func snapshot() -> [CareAuditEntry] {
        inner.snapshot()
    }

    func armReserveGate(failCompleteConfirm: Bool) {
        state.withLock {
            $0.gateReserve = true
            $0.failCompleteConfirm = failCompleteConfirm
            $0.didEnter = false
        }
    }

    func waitUntilEntered() async -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            let entered = state.withLock { current -> Bool in
                guard current.didEnter else { return false }
                current.didEnter = false
                return true
            }
            if entered {
                return true
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func releaseGate() {
        releaseSemaphore.signal()
    }

    private func notifyEnteredAndWaitForRelease() {
        state.withLock { $0.didEnter = true }
        _ = releaseSemaphore.wait(timeout: .now() + .seconds(5))
    }

    func reserveForConfirm(_ attempt: CareAuditAttempt) -> CareAuditReservationToken? {
        let (shouldGate, shouldFail) = state.withLock { current -> (Bool, Bool) in
            if current.gateReserve,
               attempt.action == .care(.cleanupConfirm) || attempt.action == .care(.uninstallConfirm) {
                current.gateReserve = false
                return (true, current.failRecord)
            }
            if let expectedAction = current.gateAction, attempt.action == .care(expectedAction) {
                current.gateAction = nil
                return (true, current.failRecord)
            }
            return (false, current.failRecord)
        }
        if shouldGate {
            notifyEnteredAndWaitForRelease()
        }
        if shouldFail {
            return nil
        }
        return inner.reserveForConfirm(attempt)
    }

    @discardableResult
    func completeConfirm(_ attempt: CareAuditAttempt, reservation: CareAuditReservationToken) -> Bool {
        let shouldFail = state.withLock { $0.failCompleteConfirm }
        if shouldFail {
            return false
        }
        return inner.completeConfirm(attempt, reservation: reservation)
    }

    @discardableResult
    func record(_ attempt: CareAuditAttempt) -> Bool {
        let (shouldGate, shouldFail) = state.withLock { current -> (Bool, Bool) in
            let gate = current.gateAction.map { attempt.action == .care($0) } == true && attempt
                .outcome == .status(.done)
            if gate {
                current.gateAction = nil
            }
            return (gate, current.failRecord)
        }
        if shouldGate {
            notifyEnteredAndWaitForRelease()
        }
        if shouldFail {
            return false
        }
        return inner.record(attempt)
    }
}

@Suite("Host Care Authority Audit Wait and Revocation Hardening Tests")
struct HostCareAuthorityHardeningTests {
    @Test("View-only toggle during audit wait blocks cleanup preview, app list, and uninstall preview delivery")
    @MainActor
    func viewOnlyDuringAuditWaitBlocksPreviewAndAppListDelivery() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let appsDir = fixture.homeDir.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        let appURL = try createMinimalApp(in: appsDir, name: "SampleApp", bundleID: "org.example.sample")

        let appPath = CareFiles.canonicalRealPath(appURL.path)

        let auditLog = GatedCareAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)

        try await assertViewOnlyDuringAuditWaitRefuses(
            message: .requestCarePreview(requestID: UUID(), target: .cleanup),
            gatedAction: .cleanupPreview,
            auditLog: auditLog,
            controller: controller,
            client: client
        )
        #expect(controller.care.previewLedger.latestPreview == nil)

        await controller.setViewOnly(false)
        try await assertViewOnlyDuringAuditWaitRefuses(
            message: .listCareApps(requestID: UUID()),
            gatedAction: .listApps,
            auditLog: auditLog,
            controller: controller,
            client: client
        )

        await controller.setViewOnly(false)
        try await assertViewOnlyDuringAuditWaitRefuses(
            message: .requestCarePreview(requestID: UUID(), target: .uninstall(bundlePath: appPath)),
            gatedAction: .uninstallPreview,
            auditLog: auditLog,
            controller: controller,
            client: client
        )
        #expect(controller.care.previewLedger.latestPreview == nil)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Superseded preview epoch during audit wait refuses older preview instead of overwriting ledger")
    @MainActor
    func supersededPreviewEpochDuringAuditWaitRefusesOlderPreview() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let auditLog = GatedCareAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)

        auditLog.armRecordGate(for: .cleanupPreview)
        let req1 = UUID()
        try await HostCleanupTestSupport.sendControl(
            .requestCarePreview(requestID: req1, target: .cleanup),
            on: client
        )
        #expect(await auditLog.waitUntilEntered())

        controller.care.authorityGate.bumpPreviewEpoch()
        auditLog.releaseGate()

        let reply = try await receiveControl(on: client)
        guard case let .careActionResult(result) = reply else {
            Issue.record("Expected refusedStalePreview for superseded audit wait, got \(reply)")
            return
        }
        #expect(result.requestID == req1)
        #expect(result.status == .refusedStalePreview)
        #expect(controller.care.previewLedger.latestPreview == nil)
        let matchingEntries = auditLog.snapshot().filter { $0.requestID == req1.uuidString }
        #expect(matchingEntries.map(\.result) == ["started", "refused_stale_preview"])

        await client.close()
        await controller.stopHosting()
    }

    @Test("Failed final audit append after post-reservation revocation returns failed instead of refusedViewOnly")
    @MainActor
    func failedFinalAuditAppendAfterPostReservationRevocationReturnsFailed() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let auditLog = GatedCareAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)

        try await HostCleanupTestSupport.sendControl(
            .requestCarePreview(requestID: UUID(), target: .cleanup),
            on: client
        )
        let preview = try await HostCleanupTestSupport.receiveCleanupPreview(on: client)
        try await waitUntilMain { auditLog.snapshot().count == 2 }
        auditLog.armReserveGate(failCompleteConfirm: true)
        let confirmReq = UUID()
        try await HostCleanupTestSupport.sendControl(
            .confirmCarePreview(requestID: confirmReq, previewID: preview.previewID, kind: .cleanup),
            on: client
        )
        #expect(await auditLog.waitUntilEntered())
        await controller.setViewOnly(true)
        auditLog.releaseGate()

        let result = try await HostCleanupTestSupport.receiveCareActionResult(on: client)
        #expect(result.requestID == confirmReq)
        #expect(result.status == .failed)
        #expect(controller.lastError != nil)
        #expect(FileManager.default.fileExists(atPath: fixture.cacheFile.path))

        await client.close()
        await controller.stopHosting()
    }

    @Test("App list revoked then re-enabled during audit wait is refused with final refusal result")
    @MainActor
    func appListRevokedThenReenabledDuringAuditWaitIsRefusedWithFinalResult() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let auditLog = GatedCareAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)

        let listReq = UUID()
        auditLog.armRecordGate(for: .listApps)
        try await HostCleanupTestSupport.sendControl(.listCareApps(requestID: listReq), on: client)
        #expect(await auditLog.waitUntilEntered())
        await controller.setViewOnly(true)
        await controller.setViewOnly(false)
        auditLog.releaseGate()

        let reply = try await receiveControl(on: client)
        guard case let .careActionResult(result) = reply else {
            Issue.record("Expected refusedViewOnly for revoked-then-restored app list, got \(reply)")
            return
        }
        #expect(result.requestID == listReq)
        #expect(result.action == .listApps)
        #expect(result.status == .refusedViewOnly)
        let matchingEntries = auditLog.snapshot().filter { $0.requestID == listReq.uuidString }
        #expect(matchingEntries.map(\.result) == ["started", "refused_view_only"])

        await client.close()
        await controller.stopHosting()
    }

    @Test("Failed audit write blocks list and preview replies instead of replying unaudited")
    @MainActor
    func failedAuditWriteBlocksListAndPreviewReplies() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let appsDir = fixture.homeDir.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        let appURL = try createMinimalApp(in: appsDir, name: "SampleApp", bundleID: "org.example.sample")
        let appPath = CareFiles.canonicalRealPath(appURL.path)

        let auditLog = GatedCareAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)
        auditLog.armFailRecord(true)

        let requests: [(CareActionKind, ControlMessage)] = [
            (.listApps, .listCareApps(requestID: UUID())),
            (.cleanupPreview, .requestCarePreview(requestID: UUID(), target: .cleanup)),
            (.uninstallPreview, .requestCarePreview(requestID: UUID(), target: .uninstall(bundlePath: appPath)))
        ]
        for (expectedAction, message) in requests {
            try await HostCleanupTestSupport.sendControl(message, on: client)
            let reply = try await receiveControl(on: client)
            guard case let .careActionResult(result) = reply else {
                Issue.record("Expected failed result when audit write fails for \(expectedAction), got \(reply)")
                continue
            }
            #expect(result.action == expectedAction)
            #expect(result.status == .failed)
        }
        #expect(controller.care.previewLedger.latestPreview == nil)
        #expect(controller.lastError != nil)
        #expect(auditLog.snapshot().isEmpty)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Failed final audit append after list reply still leaves durable started audit entry on disk")
    @MainActor
    func failedFinalAuditAppendAfterListReplyLeavesDurableStartedEntry() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let auditLog = HostAuditLog(directoryURL: fixture.auditDir)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: auditLog.activeFileURL.path
            )
        }
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)
        let arbiter = try #require(controller.sessionArbiter)

        let listReq = UUID()
        let lockedAfterStarted = Mutex(false)
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            let shouldLock = lockedAfterStarted.withLock { already -> Bool in
                guard !already else { return false }
                already = true
                return true
            }
            if shouldLock {
                let onDisk = auditLog.readEntries().filter { $0.requestID == listReq.uuidString }
                #expect(onDisk.map(\.result) == ["started"])
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o400],
                    ofItemAtPath: auditLog.activeFileURL.path
                )
            }
            try await proceed()
        }

        try await HostCleanupTestSupport.sendControl(.listCareApps(requestID: listReq), on: client)
        let reply = try await receiveControl(on: client)
        if case .careAppList = reply {} else {
            Issue.record("Expected careAppList, got \(reply)")
        }

        let deadline = ContinuousClock.now + .seconds(3)
        while controller.lastError == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.lastError != nil)
        let entries = auditLog.readEntries().filter { $0.requestID == listReq.uuidString }
        #expect(entries.map(\.result) == ["started"])

        await client.close()
        await controller.stopHosting()
    }

    @Test("Transport send error under valid grant logs failed instead of refused_view_only")
    @MainActor
    func transportSendErrorUnderValidGrantLogsFailedInsteadOfRefusedViewOnly() async throws {
        let fixture = try HostCleanupTestSupport.makeTempHomeFixture()
        defer { fixture.cleanup() }
        let auditLog = GatedCareAuditLog(protectedDirectoryPath: fixture.auditDir.path)
        let controller = try HostCleanupTestSupport.makeCareController(homeDir: fixture.homeDir, auditLog: auditLog)
        let client = try await HostCleanupTestSupport.startPairedCareSession(on: controller)

        let sessionID = try #require(controller.activeSessionID)
        let grant = try #require(controller.care.authorityGate.captureConfirmGrant(for: sessionID))
        let detachedArbiter = HostSessionArbiter(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore(),
            defaultInputEnabled: true
        )
        let peer = CareSessionPeer(
            sessionID: sessionID,
            host: detachedArbiter,
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test"
        )
        let listReq = UUID()
        let appList = try CareAppList(requestID: listReq, apps: [], omittedAppCount: 0, didHitTimeLimit: false)
        await controller.commitAuditedCareReply(
            CareAuditSummary(requestID: listReq, action: .listApps, paths: [], result: .done),
            context: HostSessionController.AuthorizedCareReplyContext(message: .careAppList(appList), grant: grant),
            peer: peer
        )
        let entries = auditLog.snapshot().filter { $0.requestID == listReq.uuidString }
        #expect(entries.last?.result == "failed")
        #expect(!entries.contains { $0.result == "refused_view_only" })

        await client.close()
        await controller.stopHosting()
    }
}

private extension HostCareAuthorityHardeningTests {
    @MainActor
    func assertViewOnlyDuringAuditWaitRefuses(
        message: ControlMessage,
        gatedAction: CareActionKind,
        auditLog: GatedCareAuditLog,
        controller: HostSessionController,
        client: ClientQuicTransport
    ) async throws {
        let countBefore = auditLog.snapshot().count
        auditLog.armRecordGate(for: gatedAction)
        try await HostCleanupTestSupport.sendControl(message, on: client)
        #expect(await auditLog.waitUntilEntered())
        await controller.setViewOnly(true)
        auditLog.releaseGate()
        let reply = try await receiveControl(on: client)
        guard case let .careActionResult(result) = reply else {
            Issue.record("Expected refusedViewOnly result for \(gatedAction), got \(reply)")
            return
        }
        #expect(result.action == gatedAction)
        #expect(result.status == .refusedViewOnly)
        let added = Array(auditLog.snapshot().dropFirst(countBefore))
        #expect(added.map(\.result) == ["started", "refused_view_only"])
    }

    func receiveControl(on client: ClientQuicTransport) async throws -> ControlMessage {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               let message = try? ControlMessage.decode(frame.payload) {
                switch message {
                case .carePreview, .careAppList, .careActionResult:
                    return message
                default:
                    continue
                }
            }
        }
        throw CancellationError()
    }

    func createMinimalApp(in dir: URL, name: String, bundleID: String) throws -> URL {
        let appURL = dir.appendingPathComponent("\(name).app", isDirectory: true)
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleName": name,
            "CFBundleIdentifier": bundleID,
            "CFBundleExecutable": name,
            "CFBundlePackageType": "APPL"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))
        let execURL = macOSDir.appendingPathComponent(name)
        try Data("#!/bin/sh\n".utf8).write(to: execURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)
        return appURL
    }
}
