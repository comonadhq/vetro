import CoreProtocol
import CryptoKit
import CryptoNoise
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

enum CareAuditOutcome: Equatable, Sendable {
    case started
    case status(CareActionStatus)

    var label: String {
        switch self {
        case .started: "started"
        case let .status(status): CareAuditFormatter.statusLabel(status)
        }
    }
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
    let outcome: CareAuditOutcome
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
        self.init(
            deviceName: deviceName,
            peerKeyFingerprint: peerKeyFingerprint,
            sessionID: sessionID,
            requestID: requestID,
            previewID: previewID,
            action: action,
            paths: paths,
            denials: denials,
            outcome: .status(result),
            removedCount: removedCount,
            freedBytes: freedBytes
        )
    }

    init(
        deviceName: String,
        peerKeyFingerprint: String,
        sessionID: UUID?,
        requestID: UUID,
        previewID: UUID?,
        action: CareActionKind,
        paths: [String] = [],
        denials: [CareAuditDenial] = [],
        outcome: CareAuditOutcome,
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
        self.outcome = outcome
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

struct CareAuditReservationToken: Equatable, Hashable, Sendable {
    let id: UUID

    init(id: UUID = UUID()) {
        self.id = id
    }
}

protocol CareAuditLogging: Sendable {
    var protectedDirectoryPath: String { get }
    func reserveForRead(_ attempt: CareAuditAttempt) -> CareAuditReservationToken?
    func reserveForConfirm(_ attempt: CareAuditAttempt) -> CareAuditReservationToken?
    @discardableResult
    func completeConfirm(_ attempt: CareAuditAttempt, reservation: CareAuditReservationToken) -> Bool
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

    func reserveForRead(_: CareAuditAttempt) -> CareAuditReservationToken? {
        CareAuditReservationToken()
    }

    func reserveForConfirm(_ attempt: CareAuditAttempt) -> CareAuditReservationToken? {
        record(attempt) ? CareAuditReservationToken() : nil
    }

    @discardableResult
    func completeConfirm(_ attempt: CareAuditAttempt, reservation _: CareAuditReservationToken) -> Bool {
        record(attempt)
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

func makeCareAuditEntry(from attempt: CareAuditAttempt, timestamp: Date) -> CareAuditEntry {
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
        result: attempt.outcome.label,
        removedCount: attempt.removedCount,
        freedBytes: attempt.freedBytes
    )
}
