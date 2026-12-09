import CoreProtocol
import Darwin
import Foundation
import Testing
@testable import VetroHost

extension HostAuditLogTests {
    @Test("Broken trailing line is repaired before rotation so archive never keeps corrupt tail")
    func brokenTrailingLineIsRepairedBeforeRotation() throws {
        let tempRoot = try makeTempAuditDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let log = HostAuditLog(
            directoryURL: auditDir,
            maxFileBytes: 640,
            now: { Date(timeIntervalSince1970: 1_796_700_000) }
        )

        let first = makeAuditAttempt(
            requestID: UUID(),
            action: .cleanupPreview,
            paths: ["~/Library/Caches/com.example/item-one.cache"],
            result: .done
        )
        #expect(log.record(first) == true)

        let corruptTail = "{\"timestamp\":\"2026-broken-tail-without-newline"
        let handle = try FileHandle(forWritingTo: log.activeFileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(corruptTail.utf8))
        try handle.close()

        let second = makeAuditAttempt(
            requestID: UUID(),
            action: .cleanupPreview,
            paths: ["~/Library/Caches/com.example/item-two-long-entry-to-trigger-rotation.cache"],
            result: .done
        )
        #expect(log.record(second) == true)
        #expect(FileManager.default.fileExists(atPath: log.rotatedFileURL.path))
        let archived = try String(contentsOf: log.rotatedFileURL, encoding: .utf8)
        #expect(!archived.contains("2026-broken-tail"))
        #expect(archived.hasSuffix("\n"))
    }

    @Test("Pending confirm started record is never rotated out or discarded by later records")
    func pendingConfirmStartedRecordIsNotDiscardedByRotation() throws {
        let tempRoot = try makeTempAuditDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let log = HostAuditLog(
            directoryURL: auditDir,
            maxFileBytes: 1800,
            now: { Date(timeIntervalSince1970: 1_796_700_000) }
        )

        let confirmReqID = UUID()
        let started = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: confirmReqID,
            previewID: UUID(),
            action: .cleanupConfirm,
            paths: ["~/Library/Caches/com.example/a.bin"],
            outcome: .started
        )
        let token = try #require(log.reserveForConfirm(started))

        for idx in 0 ..< 4 {
            _ = log.record(makeAuditAttempt(
                requestID: UUID(),
                action: .cleanupPreview,
                paths: ["~/Library/Caches/com.example/filler-\(idx)-\(String(repeating: "x", count: 80)).bin"],
                result: .done
            ))
        }

        let entries = log.readEntries()
        #expect(entries.contains { $0.requestID == confirmReqID.uuidString && $0.result == "started" })
        #expect(!FileManager.default.fileExists(atPath: log.rotatedFileURL.path))
        #expect(log.completeConfirm(
            makeAuditAttempt(requestID: confirmReqID, action: .cleanupConfirm, paths: started.paths, result: .done),
            reservation: token
        ) == true)
    }

    @Test("Confirm reservation covers JSON-escaped recovery paths without needing another rotation")
    func confirmReservationCoversJsonEscapedRecoveryPaths() throws {
        let tempRoot = try makeTempAuditDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let escapedName = String(repeating: "\u{0001}", count: 50) + ".cache"
        let escapedPath = "~/Library/Caches/com.example/\(escapedName)"
        let log = HostAuditLog(
            directoryURL: auditDir,
            maxFileBytes: 2500,
            now: { Date(timeIntervalSince1970: 1_796_700_000) }
        )

        let seed = makeAuditAttempt(
            requestID: UUID(),
            action: .cleanupPreview,
            paths: ["~/Library/Caches/com.example/\(String(repeating: "s", count: 240)).bin"],
            result: .done
        )
        #expect(log.record(seed) == true)

        let reqID = UUID()
        let prevID = UUID()
        let started = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: seed.sessionID,
            requestID: reqID,
            previewID: prevID,
            action: .cleanupConfirm,
            paths: [escapedPath],
            outcome: .started
        )
        let token = try #require(log.reserveForConfirm(started))
        #expect(FileManager.default.fileExists(atPath: log.rotatedFileURL.path))

        try? FileManager.default.removeItem(at: log.rotatedFileURL)
        try FileManager.default.createDirectory(at: log.rotatedFileURL, withIntermediateDirectories: true)
        try Data("block".utf8).write(to: log.rotatedFileURL.appendingPathComponent("lock"))

        let recoveryName = CareFiles.makeVisibleRecoveryName(for: escapedName, suffix: "12345678")
        let recoveryPath = "~/Library/Caches/com.example/\(recoveryName)"
        let finalAttempt = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: seed.sessionID,
            requestID: reqID,
            previewID: prevID,
            action: .cleanupConfirm,
            paths: [escapedPath],
            denials: [
                CareAuditDenial(path: escapedPath, reason: "permission_denied"),
                CareAuditDenial(path: recoveryPath, reason: "rollback_recovered")
            ],
            result: .partial
        )
        #expect(log.completeConfirm(finalAttempt, reservation: token) == true)
    }

    @Test("Plain record reusing requestID cannot consume confirm reservation and forged tokens fail")
    func plainRecordReusingRequestIDCannotConsumeConfirmReservation() throws {
        let tempRoot = try makeTempAuditDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let log = HostAuditLog(
            directoryURL: auditDir,
            maxFileBytes: 1800,
            now: { Date(timeIntervalSince1970: 1_796_700_000) }
        )

        let sharedRequestID = UUID()
        let path = "~/Library/Caches/com.example/token-protected.cache"
        let started = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: sharedRequestID,
            previewID: UUID(),
            action: .cleanupConfirm,
            paths: [path],
            outcome: .started
        )
        let token = try #require(log.reserveForConfirm(started))

        let forgedAttempt = makeAuditAttempt(
            requestID: sharedRequestID,
            action: .cleanupPreview,
            paths: [path],
            result: .refusedPolicy
        )
        #expect(log.completeConfirm(forgedAttempt, reservation: CareAuditReservationToken()) == false)
        _ = log.record(forgedAttempt)
        let filler = makeAuditAttempt(
            requestID: UUID(),
            action: .cleanupPreview,
            paths: ["~/Library/Caches/com.example/\(String(repeating: "f", count: 400)).bin"],
            result: .done
        )
        #expect(log.record(filler) == false)

        let finalAttempt = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: started.sessionID,
            requestID: sharedRequestID,
            previewID: started.previewID,
            action: .cleanupConfirm,
            paths: [path],
            denials: [CareAuditDenial(path: path, reason: "permission_denied")],
            result: .partial
        )
        #expect(log.completeConfirm(finalAttempt, reservation: token) == true)
        #expect(log.completeConfirm(finalAttempt, reservation: token) == false)
    }

    @Test("Failed final confirm append releases reserved bytes instead of leaking capacity")
    func failedFinalConfirmAppendReleasesReservedBytes() throws {
        let tempRoot = try makeTempAuditDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let log = HostAuditLog(
            directoryURL: auditDir,
            maxFileBytes: 1800,
            now: { Date(timeIntervalSince1970: 1_796_700_000) }
        )

        let reqID = UUID()
        let prevID = UUID()
        let path = "~/Library/Caches/com.example/release-test.cache"
        let started = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: reqID,
            previewID: prevID,
            action: .cleanupConfirm,
            paths: [path],
            outcome: .started
        )
        let token = try #require(log.reserveForConfirm(started))

        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: log.activeFileURL.path)
        let failedFinal = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: started.sessionID,
            requestID: reqID,
            previewID: prevID,
            action: .cleanupConfirm,
            paths: [path],
            result: .done
        )
        #expect(log.completeConfirm(failedFinal, reservation: token) == false)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: log.activeFileURL.path)
        let nextReserve = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: UUID(),
            previewID: UUID(),
            action: .cleanupConfirm,
            paths: [path],
            outcome: .started
        )
        #expect(log.reserveForConfirm(nextReserve) != nil)
    }

    @Test("Write-ahead reservation with skipped denials commits started and final result without rotation")
    func writeAheadReservationWithDenialsCommitsStartedAndFinalResult() throws {
        let tempRoot = try makeTempAuditDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let log = HostAuditLog(
            directoryURL: auditDir,
            maxFileBytes: 2400,
            now: { Date(timeIntervalSince1970: 1_796_700_000) }
        )

        let reqID = UUID()
        let skippedDenials = [
            CareAuditDenial(path: "~/Library/Caches/com.apple.Safari/db", reason: "apple_owned_path")
        ]
        let started = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: reqID,
            previewID: UUID(),
            action: .cleanupPreview,
            paths: [],
            denials: skippedDenials,
            outcome: .started
        )
        let token = try #require(log.reserveForConfirm(started))
        #expect(log.readEntries().map(\.result) == ["started"])

        try FileManager.default.createDirectory(at: log.rotatedFileURL, withIntermediateDirectories: true)
        try Data("block".utf8).write(to: log.rotatedFileURL.appendingPathComponent("lock"))

        let finalDone = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: started.sessionID,
            requestID: reqID,
            previewID: started.previewID,
            action: .cleanupPreview,
            paths: [],
            denials: skippedDenials,
            result: .done
        )
        #expect(log.completeConfirm(finalDone, reservation: token) == true)
        let entries = log.readEntries()
        #expect(entries.map(\.result) == ["started", "done"])
        #expect(entries.last?.denials == skippedDenials)
    }

    private func makeTempAuditDir() throws -> URL {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-audit-harden-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        return tempRoot
    }

    private func makeAuditAttempt(
        requestID: UUID,
        action: CareActionKind,
        paths: [String],
        result: CareActionStatus
    ) -> CareAuditAttempt {
        CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: requestID,
            previewID: nil,
            action: action,
            paths: paths,
            result: result
        )
    }
}
