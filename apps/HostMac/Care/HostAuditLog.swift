import CoreProtocol
import CryptoKit
import CryptoNoise
import Darwin
import Foundation
import Synchronization

struct CareAuditDenial: Codable, Equatable, Sendable {
    let path: String?
    let reason: String
}

struct CareAuditEntry: Codable, Equatable, Sendable {
    let timestamp: String
    let deviceName: String
    let peerKeyFingerprint: String
    let sessionID: String?
    let requestID: String
    let previewID: String?
    let action: String
    let paths: [String]
    let denials: [CareAuditDenial]
    let result: String
    let removedCount: UInt32
    let freedBytes: UInt64
}

struct CareAuditAttempt: Equatable, Sendable {
    let deviceName: String
    let peerKeyFingerprint: String
    let sessionID: UUID?
    let requestID: UUID
    let previewID: UUID?
    let action: CareActionKind
    let paths: [String]
    let denials: [CareAuditDenial]
    let result: CareActionStatus
    let removedCount: UInt32
    let freedBytes: UInt64

    init(
        deviceName: String,
        peerKeyFingerprint: String,
        sessionID: UUID?,
        requestID: UUID,
        previewID: UUID?,
        action: CareActionKind,
        paths: [String] = [],
        denials: [CareAuditDenial] = [],
        result: CareActionStatus,
        removedCount: UInt32 = 0,
        freedBytes: UInt64 = 0
    ) {
        self.deviceName = deviceName
        self.peerKeyFingerprint = peerKeyFingerprint
        self.sessionID = sessionID
        self.requestID = requestID
        self.previewID = previewID
        self.action = action
        self.paths = paths
        self.denials = denials
        self.result = result
        self.removedCount = removedCount
        self.freedBytes = freedBytes
    }
}

enum CareAuditFormatter {
    static func peerKeyFingerprint(for publicKey: NoisePublicKey?) -> String {
        guard let publicKey else {
            return "unknown"
        }
        let digest = SHA256.hash(data: publicKey.rawBytes)
        return "sha256:" + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func actionLabel(_ action: CareActionKind) -> String {
        switch action {
        case .listApps: "list_apps"
        case .cleanupPreview: "cleanup_preview"
        case .cleanupConfirm: "cleanup_confirm"
        case .cleanupCancel: "cleanup_cancel"
        case .uninstallPreview: "uninstall_preview"
        case .uninstallConfirm: "uninstall_confirm"
        case .uninstallCancel: "uninstall_cancel"
        }
    }

    static func statusLabel(_ status: CareActionStatus) -> String {
        switch status {
        case .done: "done"
        case .partial: "partial"
        case .cancelled: "cancelled"
        case .refusedViewOnly: "refused_view_only"
        case .refusedNotReady: "refused_not_ready"
        case .refusedStalePreview: "refused_stale_preview"
        case .refusedProtected: "refused_protected"
        case .refusedRunningApp: "refused_running_app"
        case .refusedVetroHost: "refused_vetro_host"
        case .refusedPolicy: "refused_policy"
        case .failed: "failed"
        }
    }

    static func denialReasonLabel(_ reason: CareDenialReason) -> String {
        switch reason {
        case .outsideAllowlist: "outside_allowlist"
        case .appContainer: "app_container"
        case .appleOwnedPath: "apple_owned_path"
        case .symlink: "symlink"
        case .notRegularFile: "not_regular_file"
        case .auditLogProtected: "audit_log_protected"
        case .permissionDenied: "permission_denied"
        case .systemProtected, .restrictedBundle, .vetroHostProtected,
             .runningApp, .notAppBundle, .disappeared, .walkTimedOut, .removalFailed:
            extendedDenialReasonLabel(reason)
        }
    }

    private static func extendedDenialReasonLabel(_ reason: CareDenialReason) -> String {
        switch reason {
        case .systemProtected: "system_protected"
        case .restrictedBundle: "restricted_bundle"
        case .vetroHostProtected: "vetro_host_protected"
        case .runningApp: "running_app"
        case .notAppBundle: "not_app_bundle"
        case .disappeared: "disappeared"
        case .walkTimedOut: "walk_timed_out"
        case .removalFailed: "removal_failed"
        case .outsideAllowlist, .appContainer, .appleOwnedPath, .symlink,
             .notRegularFile, .auditLogProtected, .permissionDenied:
            "outside_allowlist"
        }
    }
}

protocol CareAuditLogging: Sendable {
    var protectedDirectoryPath: String { get }
    func verifyWritable() -> Bool
    @discardableResult
    func record(_ attempt: CareAuditAttempt) -> Bool
}

final class InMemoryCareAuditLog: CareAuditLogging {
    let protectedDirectoryPath: String
    private let entries = Mutex<[CareAuditEntry]>([])
    private let now: @Sendable () -> Date

    init(
        protectedDirectoryPath: String = "/var/empty/vetro-audit",
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.protectedDirectoryPath = protectedDirectoryPath
        self.now = now
    }

    func verifyWritable() -> Bool {
        true
    }

    @discardableResult
    func record(_ attempt: CareAuditAttempt) -> Bool {
        let entry = makeCareAuditEntry(from: attempt, timestamp: now())
        entries.withLock { $0.append(entry) }
        return true
    }

    func snapshot() -> [CareAuditEntry] {
        entries.withLock { $0 }
    }
}

final class HostAuditLog: CareAuditLogging {
    static let defaultMaxFileBytes = 1_048_576
    static let activeFileName = "care-audit.jsonl"
    static let rotatedFileName = "care-audit.1.jsonl"

    let directoryURL: URL
    let activeFileURL: URL
    let rotatedFileURL: URL
    let maxFileBytes: Int

    var protectedDirectoryPath: String {
        directoryURL.path
    }

    private let lock = Mutex<Void>(())
    private let now: @Sendable () -> Date

    init(
        directoryURL: URL,
        maxFileBytes: Int = HostAuditLog.defaultMaxFileBytes,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.directoryURL = directoryURL.standardizedFileURL
        activeFileURL = self.directoryURL.appendingPathComponent(Self.activeFileName, isDirectory: false)
        rotatedFileURL = self.directoryURL.appendingPathComponent(Self.rotatedFileName, isDirectory: false)
        self.maxFileBytes = max(256, maxFileBytes)
        self.now = now
    }

    static func defaultApplicationSupportDirectory(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "uk.co.comonad.vetro.host",
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectoryURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("care-audit", isDirectory: true)
    }

    func verifyWritable() -> Bool {
        lock.withLock { _ in
            guard ensureAuditDirectoryLocked() else {
                return false
            }
            let fd = open(activeFileURL.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, mode_t(0o600))
            guard fd >= 0 else {
                return false
            }
            defer { close(fd) }
            var fileStat = stat()
            return fstat(fd, &fileStat) == 0 && (fileStat.st_mode & S_IFMT) == S_IFREG
        }
    }

    @discardableResult
    func record(_ attempt: CareAuditAttempt) -> Bool {
        let entry = makeCareAuditEntry(from: attempt, timestamp: now())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var lineData = try? encoder.encode(entry) else {
            return false
        }
        lineData.append(0x0A)
        guard lineData.count <= maxFileBytes else {
            return false
        }
        return lock.withLock { _ in
            appendLocked(lineData)
        }
    }

    func readEntries() -> [CareAuditEntry] {
        lock.withLock { _ in
            readEntriesLocked(from: rotatedFileURL) + readEntriesLocked(from: activeFileURL)
        }
    }

    private func appendLocked(_ lineData: Data) -> Bool {
        guard ensureAuditDirectoryLocked() else {
            return false
        }
        if shouldRotate(incomingByteCount: lineData.count) {
            guard rotateLocked() else {
                return false
            }
        }
        return writeAppendNoFollow(lineData, to: activeFileURL)
    }

    private func ensureAuditDirectoryLocked() -> Bool {
        var dirStat = stat()
        if lstat(directoryURL.path, &dirStat) == 0 {
            return (dirStat.st_mode & S_IFMT) == S_IFDIR
        }
        do {
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            guard lstat(directoryURL.path, &dirStat) == 0 else {
                return false
            }
            return (dirStat.st_mode & S_IFMT) == S_IFDIR
        } catch {
            return false
        }
    }

    private func shouldRotate(incomingByteCount: Int) -> Bool {
        var fileStat = stat()
        guard lstat(activeFileURL.path, &fileStat) == 0, (fileStat.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        let currentSize = Int(max(0, fileStat.st_size))
        return currentSize > 0 && (currentSize + incomingByteCount > maxFileBytes)
    }

    private func rotateLocked() -> Bool {
        var activeStat = stat()
        guard lstat(activeFileURL.path, &activeStat) == 0,
              (activeStat.st_mode & S_IFMT) == S_IFREG
        else {
            return false
        }
        var rotatedStat = stat()
        if lstat(rotatedFileURL.path, &rotatedStat) == 0,
           (rotatedStat.st_mode & S_IFMT) == S_IFDIR {
            return false
        }
        return Darwin.rename(activeFileURL.path, rotatedFileURL.path) == 0
    }

    private func writeAppendNoFollow(_ data: Data, to url: URL) -> Bool {
        let flags = O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW
        let fd = open(url.path, flags, mode_t(0o600))
        guard fd >= 0 else {
            return false
        }
        defer { close(fd) }
        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG,
              Int(max(0, fileStat.st_size)) + data.count <= maxFileBytes
        else {
            return false
        }
        return data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return true
            }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.write(fd, baseAddress.advanced(by: offset), rawBuffer.count - offset)
                if written < 0 {
                    if errno == EINTR {
                        continue
                    }
                    return false
                }
                if written == 0 {
                    return false
                }
                offset += written
            }
            return true
        }
    }

    private func readEntriesLocked(from url: URL) -> [CareAuditEntry] {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8)
        else {
            return []
        }
        let decoder = JSONDecoder()
        return content
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line in
                try? decoder.decode(CareAuditEntry.self, from: Data(line.utf8))
            }
    }
}

private func makeCareAuditEntry(from attempt: CareAuditAttempt, timestamp: Date) -> CareAuditEntry {
    let formattedTimestamp = timestamp.formatted(
        Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    )
    return CareAuditEntry(
        timestamp: formattedTimestamp,
        deviceName: attempt.deviceName,
        peerKeyFingerprint: attempt.peerKeyFingerprint,
        sessionID: attempt.sessionID?.uuidString,
        requestID: attempt.requestID.uuidString,
        previewID: attempt.previewID?.uuidString,
        action: CareAuditFormatter.actionLabel(attempt.action),
        paths: attempt.paths,
        denials: attempt.denials,
        result: CareAuditFormatter.statusLabel(attempt.result),
        removedCount: attempt.removedCount,
        freedBytes: attempt.freedBytes
    )
}
