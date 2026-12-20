import Foundation

public struct HostLockStatePayload: Equatable, Hashable, Sendable {
    public let isScreenLocked: Bool
    public let isRemoteUnlockEnabled: Bool
    public let isRemoteUnlockConfigured: Bool

    public init(
        isScreenLocked: Bool,
        isRemoteUnlockEnabled: Bool,
        isRemoteUnlockConfigured: Bool
    ) {
        self.isScreenLocked = isScreenLocked
        self.isRemoteUnlockEnabled = isRemoteUnlockEnabled
        self.isRemoteUnlockConfigured = isRemoteUnlockConfigured
    }
}

public struct UnlockChallengePayload: Equatable, Hashable, Sendable {
    public static let nonceByteCount = 32
    public static let challengeTTLSeconds: UInt64 = 30

    public let requestID: UUID
    public let challengeID: UUID
    public let nonce: Data
    public let expiresAtUnixSeconds: UInt64

    public init(
        requestID: UUID,
        challengeID: UUID,
        nonce: Data,
        expiresAtUnixSeconds: UInt64
    ) throws(ProtocolError) {
        guard nonce.count == Self.nonceByteCount else {
            throw .valueOutOfRange("unlock challenge nonce must be \(Self.nonceByteCount) bytes")
        }
        guard expiresAtUnixSeconds > 0 else {
            throw .valueOutOfRange("unlock challenge expiry must be positive")
        }
        self.requestID = requestID
        self.challengeID = challengeID
        self.nonce = nonce
        self.expiresAtUnixSeconds = expiresAtUnixSeconds
    }
}

public enum BiometricUnlockClientOutcome: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case authenticated = 1
    case cancelled = 2
    case failed = 3
    case unavailable = 4

    public var label: String {
        switch self {
        case .authenticated:
            "authenticated"
        case .cancelled:
            "cancelled"
        case .failed:
            "failed"
        case .unavailable:
            "unavailable"
        }
    }
}

public struct UnlockApprovalPayload: Equatable, Hashable, Sendable {
    public let requestID: UUID
    public let challengeID: UUID
    public let nonce: Data
    public let biometricOutcome: BiometricUnlockClientOutcome

    public init(
        requestID: UUID,
        challengeID: UUID,
        nonce: Data,
        biometricOutcome: BiometricUnlockClientOutcome
    ) throws(ProtocolError) {
        guard nonce.count == UnlockChallengePayload.nonceByteCount else {
            throw .valueOutOfRange(
                "unlock approval nonce must be \(UnlockChallengePayload.nonceByteCount) bytes"
            )
        }
        self.requestID = requestID
        self.challengeID = challengeID
        self.nonce = nonce
        self.biometricOutcome = biometricOutcome
    }
}

public enum UnlockActionStatus: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case unlocked = 1
    case refusedNotOptedIn = 2
    case refusedNotLocked = 3
    case refusedViewOnly = 4
    case refusedAccessibilityDenied = 5
    case refusedExpiredOrReplay = 6
    case refusedRateLimited = 7
    case refusedBiometryFailed = 8
    case failedKeychainUnavailable = 9
    case failedUnlockDidNotClear = 10

    public var label: String {
        switch self {
        case .unlocked:
            "unlocked"
        case .refusedNotOptedIn:
            "refused_not_opted_in"
        case .refusedNotLocked:
            "refused_not_locked"
        case .refusedViewOnly:
            "refused_view_only"
        case .refusedAccessibilityDenied:
            "refused_accessibility_denied"
        case .refusedExpiredOrReplay:
            "refused_expired_or_replay"
        case .refusedRateLimited:
            "refused_rate_limited"
        case .refusedBiometryFailed:
            "refused_biometry_failed"
        case .failedKeychainUnavailable:
            "failed_keychain_unavailable"
        case .failedUnlockDidNotClear:
            "failed_unlock_did_not_clear"
        }
    }
}

public struct UnlockResultPayload: Equatable, Hashable, Sendable {
    public let requestID: UUID
    public let status: UnlockActionStatus

    public init(requestID: UUID, status: UnlockActionStatus) {
        self.requestID = requestID
        self.status = status
    }
}
