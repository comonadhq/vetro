import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import Testing
@testable import VetroHost

@Suite("Host Care Audit Log Tests")
struct HostAuditLogTests {
    @Test(
        "Audit log records metadata as JSON Lines with zero file bytes [control:host-audit-log]"
    )
    func auditLogRecordsMetadataWithoutFileBytes() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let secretBytesMarker = "SECRET-FILE-PAYLOAD-DO-NOT-LOG-998877"
        let sampleFile = tempRoot.appendingPathComponent("sample.cache")
        try Data(secretBytesMarker.utf8).write(to: sampleFile)

        let fingerprint = CareAuditFormatter.peerKeyFingerprint(for: NoisePrivateKey().publicKey)
        let fixedDate = Date(timeIntervalSince1970: 1_796_700_000)
        let log = HostAuditLog(
            directoryURL: tempRoot.appendingPathComponent("audit", isDirectory: true),
            maxFileBytes: 1_048_576,
            now: { fixedDate }
        )

        let sessionID = UUID()
        let requestID = UUID()
        let previewID = UUID()
        let recorded = log.record(CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: fingerprint,
            sessionID: sessionID,
            requestID: requestID,
            previewID: previewID,
            action: .cleanupConfirm,
            paths: [sampleFile.path],
            denials: [CareAuditDenial(path: "~/Library/Caches/com.apple.Safari", reason: "apple_owned_path")],
            result: .partial,
            removedCount: 1,
            freedBytes: UInt64(secretBytesMarker.utf8.count)
        ))
        #expect(recorded)

        let rawActive = try String(contentsOf: log.activeFileURL, encoding: .utf8)
        #expect(!rawActive.contains(secretBytesMarker))
        let entries = log.readEntries()
        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        #expect(entry.deviceName == "Alex iPhone")
        #expect(entry.peerKeyFingerprint == fingerprint)
        #expect(entry.sessionID == sessionID.uuidString)
        #expect(entry.requestID == requestID.uuidString)
        #expect(entry.previewID == previewID.uuidString)
        #expect(entry.action == "cleanup_confirm")
        #expect(entry.paths == [sampleFile.path])
        #expect(entry.denials == [CareAuditDenial(
            path: "~/Library/Caches/com.apple.Safari",
            reason: "apple_owned_path"
        )])
        #expect(entry.result == "partial")
        #expect(entry.removedCount == 1)
        #expect(entry.freedBytes == UInt64(secretBytesMarker.utf8.count))
        #expect(entry.timestamp.hasPrefix("2026-"))
    }

    @Test("Audit log rotates at its byte cap and keeps at most one archive file")
    func auditLogRotatesAtCapWithSingleArchive() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let fingerprint = CareAuditFormatter.peerKeyFingerprint(for: NoisePrivateKey().publicKey)
        let log = HostAuditLog(
            directoryURL: auditDir,
            maxFileBytes: 512,
            now: { Date(timeIntervalSince1970: 1_796_700_000) }
        )

        for idx in 0 ..< 6 {
            let ok = log.record(CareAuditAttempt(
                deviceName: "Alex iPhone",
                peerKeyFingerprint: fingerprint,
                sessionID: UUID(),
                requestID: UUID(),
                previewID: nil,
                action: .uninstallConfirm,
                paths: ["/Applications/Example\(idx).app"],
                denials: [CareAuditDenial(path: "/Applications/Example\(idx).app", reason: "running_app")],
                result: .refusedRunningApp
            ))
            #expect(ok)
        }

        let directoryItems = try FileManager.default.contentsOfDirectory(atPath: auditDir.path).sorted()
        #expect(directoryItems == [HostAuditLog.rotatedFileName, HostAuditLog.activeFileName])
        let activeBytes = try Data(contentsOf: log.activeFileURL)
        let rotatedBytes = try Data(contentsOf: log.rotatedFileURL)
        #expect(activeBytes.count <= 512)
        #expect(rotatedBytes.count <= 512)
        #expect(String(bytes: activeBytes, encoding: .utf8) != nil)
        #expect(String(bytes: rotatedBytes, encoding: .utf8) != nil)
        #expect(HostAuditLog.defaultMaxFileBytes == 1_048_576)
    }

    @Test("Default Application Support path resolves under the provided home directory")
    func defaultDirectoryUsesProvidedHomeDirectory() {
        let fakeHome = URL(fileURLWithPath: "/tmp/vetro-fake-home", isDirectory: true)
        let dir = HostAuditLog.defaultApplicationSupportDirectory(
            bundleIdentifier: "uk.co.comonad.vetro.host",
            homeDirectoryURL: fakeHome
        )
        #expect(dir.path == "/tmp/vetro-fake-home/Library/Application Support/uk.co.comonad.vetro.host/care-audit")
    }

    @Test("Audit log rejects oversized records and refuses appending past cap when rotation fails")
    func auditLogRejectsOversizedRecordsAndFailedRotation() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let log = HostAuditLog(
            directoryURL: auditDir,
            maxFileBytes: 512,
            now: { Date(timeIntervalSince1970: 1_796_700_000) }
        )

        let hugePath = "/Applications/" + String(repeating: "a", count: 600) + ".app"
        let oversizedRecorded = log.record(CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: UUID(),
            previewID: nil,
            action: .cleanupConfirm,
            paths: [hugePath],
            result: .done
        ))
        #expect(oversizedRecorded == false)
        #expect(!FileManager.default.fileExists(atPath: log.activeFileURL.path))

        let normalAttempt = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: UUID(),
            previewID: nil,
            action: .cleanupConfirm,
            paths: ["~/Library/Caches/com.example/item.bin"],
            result: .done
        )
        #expect(log.record(normalAttempt) == true)

        try FileManager.default.createDirectory(at: log.rotatedFileURL, withIntermediateDirectories: true)
        try Data("block-rename".utf8).write(to: log.rotatedFileURL.appendingPathComponent("blocker"))
        let beforeSize = try Data(contentsOf: log.activeFileURL).count

        let secondRecorded = log.record(normalAttempt)
        let afterSize = try Data(contentsOf: log.activeFileURL).count
        #expect(secondRecorded == false)
        #expect(afterSize == beforeSize)
        #expect(afterSize <= 512)
    }

    @Test("Audit log rejects a named pipe at the active log path without blocking")
    func auditLogRejectsNamedPipeWithoutBlocking() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        try FileManager.default.createDirectory(at: auditDir, withIntermediateDirectories: true)
        let log = HostAuditLog(directoryURL: auditDir, maxFileBytes: 4096)
        #expect(Darwin.mkfifo(log.activeFileURL.path, 0o600) == 0)

        let attempt = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: UUID(),
            previewID: UUID(),
            action: .cleanupConfirm,
            paths: ["~/Library/Caches/com.example/a.bin"],
            outcome: .started
        )
        #expect(log.reserveForConfirm(attempt) == nil)
        #expect(log.record(attempt) == false)
        #expect(log.readEntries().isEmpty)
    }

    @Test("Incomplete trailing JSON line is repaired before confirm reservation so started entry decodes")
    func incompleteTrailingJsonLineIsRepairedBeforeConfirmReservation() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let log = HostAuditLog(directoryURL: auditDir, maxFileBytes: 8192)

        let first = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: UUID(),
            previewID: nil,
            action: .cleanupPreview,
            paths: ["~/Library/Caches/com.example/a.bin"],
            result: .done
        )
        #expect(log.record(first) == true)

        let handle = try FileHandle(forWritingTo: log.activeFileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"timestamp\":\"2026-truncated-line".utf8))
        try handle.close()

        let started = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: UUID(),
            previewID: UUID(),
            action: .cleanupConfirm,
            paths: ["~/Library/Caches/com.example/a.bin"],
            outcome: .started
        )
        #expect(log.reserveForConfirm(started) != nil)

        let entries = log.readEntries()
        #expect(entries.count == 2)
        #expect(entries.last?.requestID == started.requestID.uuidString)
        #expect(entries.last?.result == "started")
    }

    @Test("Confirm reservation guarantees the largest final record fits without another rotation")
    func confirmReservationGuaranteesWorstCaseFinalRecordFitsWithoutSecondRotation() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let auditDir = tempRoot.appendingPathComponent("audit", isDirectory: true)
        let log = HostAuditLog(directoryURL: auditDir, maxFileBytes: 2800)

        let paths = [
            "~/Library/Caches/com.example.alpha/segment-one-long-entry.cache",
            "~/Library/Caches/com.example.alpha/segment-two-long-entry.cache",
            "~/Library/Caches/com.example.alpha/segment-three-long-entry.cache",
            "~/Library/Caches/com.example.alpha/segment-four-long-entry.cache"
        ]
        let seed = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: UUID(),
            requestID: UUID(),
            previewID: nil,
            action: .cleanupPreview,
            paths: paths,
            result: .done
        )
        #expect(log.record(seed) == true)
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
            paths: paths,
            outcome: .started
        )
        let token = try #require(log.reserveForConfirm(started))

        try? FileManager.default.removeItem(at: log.rotatedFileURL)
        try FileManager.default.createDirectory(at: log.rotatedFileURL, withIntermediateDirectories: true)
        try Data("block".utf8).write(to: log.rotatedFileURL.appendingPathComponent("lock"))
        _ = log.record(seed)

        let worstDenials = paths.flatMap { path in
            [
                CareAuditDenial(path: path, reason: "audit_log_protected"),
                CareAuditDenial(path: "\(path).vetro-recovered-12345678", reason: "rollback_recovered")
            ]
        }
        let finalAttempt = CareAuditAttempt(
            deviceName: "Alex iPhone",
            peerKeyFingerprint: "sha256:test",
            sessionID: started.sessionID,
            requestID: reqID,
            previewID: prevID,
            action: .cleanupConfirm,
            paths: paths,
            denials: worstDenials,
            result: .partial
        )
        #expect(log.completeConfirm(finalAttempt, reservation: token) == true)
        let entries = log.readEntries()
        #expect(entries.contains { $0.requestID == reqID.uuidString && $0.result == "started" })
        #expect(entries.contains { $0.requestID == reqID.uuidString && $0.result == "partial" })
    }

    private func makeTempDir() throws -> URL {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        return tempRoot
    }
}
