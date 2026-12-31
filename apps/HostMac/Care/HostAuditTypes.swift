import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import Synchronization

struct CareAuditDenial: Codable, Equatable, Sendable {
    let path: String?
    let reason: String
}

struct CareAuditMove: Codable, Equatable, Sendable {
    let path: String
    let trashName: String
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
    let moves: [CareAuditMove]?
    let result: String
    let removedCount: UInt32
    let freedBytes: UInt64
    let currentVersion: String?
    let targetVersion: String?

    init(
        timestamp: String,
        deviceName: String,
        peerKeyFingerprint: String,
        sessionID: String?,
        requestID: String,
        previewID: String?,
        action: String,
        paths: [String],
        denials: [CareAuditDenial],
        moves: [CareAuditMove]? = nil,
        result: String,
        removedCount: UInt32,
        freedBytes: UInt64,
        currentVersion: String? = nil,
        targetVersion: String? = nil
    ) {
        self.timestamp = timestamp
        self.deviceName = deviceName
        self.peerKeyFingerprint = peerKeyFingerprint
        self.sessionID = sessionID
        self.requestID = requestID
        self.previewID = previewID
        self.action = action
        self.paths = paths
        self.denials = denials
        self.moves = moves
        self.result = result
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.currentVersion = currentVersion
        self.targetVersion = targetVersion
    }
}

enum HostAuditAction: Equatable, Sendable {
    case care(CareActionKind)
    case quitApp
    case hostUpdateCheck
    case hostUpdateInstall
    case hostUpdateRelaunch
    case hostUpdateCancel
    case biometricUnlockAttempt
    case biometricUnlockOptIn
    case biometricUnlockErase
    case biometricReconfirm
    case passwordPromptFillAttempt
    case passwordPromptFillOptIn
    case sessionEndLock
    case sessionEndSleep
    case approval(ApprovalSubject)
    case dialogButton
    case leaveField

    var label: String {
        switch self {
        case let .care(kind): CareAuditFormatter.actionLabel(kind)
        case .quitApp: "quit_app"
        case .hostUpdateCheck: "host_update_check"
        case .hostUpdateInstall: "host_update_install"
        case .hostUpdateRelaunch: "host_update_relaunch"
        case .hostUpdateCancel: "host_update_cancel"
        case .biometricUnlockAttempt: "biometric_unlock_attempt"
        case .biometricUnlockOptIn: "biometric_unlock_opt_in"
        case .biometricUnlockErase: "biometric_unlock_erase"
        case .biometricReconfirm: "biometric_reconfirm"
        case .passwordPromptFillAttempt: "password_prompt_fill_attempt"
        case .passwordPromptFillOptIn: "password_prompt_fill_opt_in"
        case .sessionEndLock: "session_end_lock"
        case .sessionEndSleep: "session_end_sleep"
        case let .approval(subject): "approval_\(subject.label)"
        case .dialogButton: "dialog_button"
        case .leaveField: "leave_field"
        }
    }
}

enum BiometricUnlockAuditResult: Equatable, Sendable {
    case status(UnlockActionStatus)
    case challengeIssued
    case enabled
    case disabled
    case erasedOnRevoke

    var label: String {
        switch self {
        case let .status(status): status.label
        case .challengeIssued: "challenge_issued"
        case .enabled: "enabled"
        case .disabled: "disabled"
        case .erasedOnRevoke: "erased_on_revoke"
        }
    }
}

enum BiometricReconfirmAuditResult: Equatable, Sendable {
    case status(BiometricReconfirmStatus)
    case requested
    case cancelled

    var label: String {
        switch self {
        case let .status(status): status.label
        case .requested: "requested"
        case .cancelled: "cancelled"
        }
    }
}

enum PasswordFillAuditResult: Equatable, Sendable {
    case status(PasswordFillStatus)
    case challengeIssued
    case enabled
    case disabled

    var label: String {
        switch self {
        case let .status(status): status.label
        case .challengeIssued: "challenge_issued"
        case .enabled: "enabled"
        case .disabled: "disabled"
        }
    }
}

enum HostUpdateAuditResult: Equatable, Sendable {
    case upToDate
    case available
    case installing
    case relaunching
    case cancelled
    case refusedNotReady
    case failure(HostUpdateFailureReason)

    var changesTheMac: Bool {
        switch self {
        case .installing, .relaunching: true
        case .upToDate, .available, .cancelled, .refusedNotReady, .failure: false
        }
    }

    var label: String {
        switch self {
        case .upToDate: "up_to_date"
        case .available: "available"
        case .installing: "installing"
        case .relaunching: "relaunching"
        case .cancelled: "cancelled"
        case .refusedNotReady: "refused_not_ready"
        case let .failure(reason): reason.auditLabel
        }
    }
}

enum CareAuditOutcome: Equatable, Sendable {
    case started
    case status(CareActionStatus)
    case hostUpdate(HostUpdateAuditResult)
    case biometricUnlock(BiometricUnlockAuditResult)
    case biometricReconfirm(BiometricReconfirmAuditResult)
    case passwordFill(PasswordFillAuditResult)
    case sessionEnd(SessionEndResult)
    case approval(ApprovalAuditResult)
    case dialog(JobAnswerResult)
    case fieldLeave(LeaveFieldResult)

    var label: String {
        switch self {
        case .started: "started"
        case let .status(status): CareAuditFormatter.statusLabel(status)
        case let .hostUpdate(result): result.label
        case let .biometricUnlock(result): result.label
        case let .biometricReconfirm(result): result.label
        case let .passwordFill(result): result.label
        case let .sessionEnd(result): result.label
        case let .approval(result): result.label
        case let .dialog(result): result.auditLabel
        case let .fieldLeave(result): result.auditLabel
        }
    }
}

extension LeaveFieldResult {
    var auditLabel: String {
        switch self {
        case .left: "left"
        case .stillOpen: "still_open"
        case .notAllowedNow: "not_allowed_now"
        }
    }
}

extension JobAnswerResult {
    var auditLabel: String {
        switch self {
        case .done: "pressed"
        case .unconfirmed: "unconfirmed"
        case .dialogChanged: "dialog_changed"
        case .buttonOff: "button_off"
        case .inputBlocked: "input_blocked"
        case .notReady: "not_ready"
        case .failed: "failed"
        }
    }
}

struct CareAuditAttempt: Equatable, Sendable {
    let deviceName: String
    let peerKeyFingerprint: String
    let sessionID: UUID?
    let requestID: UUID
    let previewID: UUID?
    let action: HostAuditAction
    let paths: [String]
    let denials: [CareAuditDenial]
    let moves: [CareAuditMove]
    let outcome: CareAuditOutcome
    let removedCount: UInt32
    let freedBytes: UInt64
    let currentVersion: String?
    let targetVersion: String?

    init(
        deviceName: String,
        peerKeyFingerprint: String,
        sessionID: UUID?,
        requestID: UUID,
        previewID: UUID?,
        action: CareActionKind,
        paths: [String] = [],
        denials: [CareAuditDenial] = [],
        moves: [CareAuditMove] = [],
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
            auditAction: .care(action),
            paths: paths,
            denials: denials,
            moves: moves,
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
        self.init(
            deviceName: deviceName,
            peerKeyFingerprint: peerKeyFingerprint,
            sessionID: sessionID,
            requestID: requestID,
            previewID: previewID,
            auditAction: .care(action),
            paths: paths,
            denials: denials,
            outcome: outcome,
            removedCount: removedCount,
            freedBytes: freedBytes
        )
    }

    init(
        deviceName: String,
        peerKeyFingerprint: String,
        sessionID: UUID?,
        requestID: UUID,
        previewID: UUID? = nil,
        auditAction: HostAuditAction,
        paths: [String] = [],
        denials: [CareAuditDenial] = [],
        moves: [CareAuditMove] = [],
        outcome: CareAuditOutcome,
        removedCount: UInt32 = 0,
        freedBytes: UInt64 = 0,
        currentVersion: String? = nil,
        targetVersion: String? = nil
    ) {
        self.deviceName = deviceName
        self.peerKeyFingerprint = peerKeyFingerprint
        self.sessionID = sessionID
        self.requestID = requestID
        self.previewID = previewID
        action = auditAction
        self.paths = paths
        self.denials = denials
        self.moves = moves
        self.outcome = outcome
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.currentVersion = currentVersion
        self.targetVersion = targetVersion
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
        case .systemProtected: "system_protected"
        case .restrictedBundle, .vetroHostProtected,
             .runningApp, .notAppBundle, .disappeared, .walkTimedOut, .removalFailed,
             .inUse, .inCloud, .interrupted, .holdsPrograms:
            extendedDenialReasonLabel(reason)
        }
    }

    private static func extendedDenialReasonLabel(_ reason: CareDenialReason) -> String {
        switch reason {
        case .restrictedBundle: "restricted_bundle"
        case .vetroHostProtected: "vetro_host_protected"
        case .runningApp: "running_app"
        case .inUse: "in_use"
        case .inCloud: "in_cloud"
        case .interrupted: "interrupted"
        case .holdsPrograms: "holds_programs"
        case .notAppBundle: "not_app_bundle"
        case .disappeared: "disappeared"
        case .walkTimedOut: "walk_timed_out"
        case .removalFailed: "removal_failed"
        case .outsideAllowlist, .appContainer, .appleOwnedPath, .symlink,
             .notRegularFile, .auditLogProtected, .permissionDenied, .systemProtected:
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
        action: attempt.action.label,
        paths: attempt.paths,
        denials: attempt.denials,
        moves: attempt.moves.isEmpty ? nil : attempt.moves,
        result: attempt.outcome.label,
        removedCount: attempt.removedCount,
        freedBytes: attempt.freedBytes,
        currentVersion: attempt.currentVersion,
        targetVersion: attempt.targetVersion
    )
}
