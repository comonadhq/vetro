import Foundation

public enum PasswordFillTarget: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case systemPrompt = 1
    case secureField = 2

    public var submitsReturn: Bool {
        self == .systemPrompt
    }

    public var label: String {
        switch self {
        case .systemPrompt:
            "system_prompt"
        case .secureField:
            "secure_field"
        }
    }
}

public struct PasswordFillStatePayload: Equatable, Hashable, Sendable {
    public let isEnabled: Bool
    public let isConfigured: Bool
    public let isSecureInputActive: Bool
    public let activeAlertID: UUID?

    public init(
        isEnabled: Bool,
        isConfigured: Bool,
        isSecureInputActive: Bool,
        activeAlertID: UUID? = nil
    ) {
        self.isEnabled = isEnabled
        self.isConfigured = isConfigured
        self.isSecureInputActive = isSecureInputActive
        self.activeAlertID = activeAlertID
    }

    public var isReady: Bool {
        isEnabled && isConfigured
    }
}

public struct PasswordFillChallengePayload: Equatable, Hashable, Sendable {
    public static let nonceByteCount = 32
    public static let challengeTTLSeconds: UInt64 = 30

    public let requestID: UUID
    public let challengeID: UUID
    public let nonce: Data
    public let expiresAtUnixSeconds: UInt64
    public let target: PasswordFillTarget

    public init(
        requestID: UUID,
        challengeID: UUID,
        nonce: Data,
        expiresAtUnixSeconds: UInt64,
        target: PasswordFillTarget
    ) throws(ProtocolError) {
        guard nonce.count == Self.nonceByteCount else {
            throw .valueOutOfRange("password fill challenge nonce must be \(Self.nonceByteCount) bytes")
        }
        guard expiresAtUnixSeconds > 0 else {
            throw .valueOutOfRange("password fill challenge expiry must be positive")
        }
        self.requestID = requestID
        self.challengeID = challengeID
        self.nonce = nonce
        self.expiresAtUnixSeconds = expiresAtUnixSeconds
        self.target = target
    }
}

public struct PasswordFillApprovalPayload: Equatable, Hashable, Sendable {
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
        guard nonce.count == PasswordFillChallengePayload.nonceByteCount else {
            throw .valueOutOfRange(
                "password fill approval nonce must be \(PasswordFillChallengePayload.nonceByteCount) bytes"
            )
        }
        self.requestID = requestID
        self.challengeID = challengeID
        self.nonce = nonce
        self.biometricOutcome = biometricOutcome
    }
}

public enum PasswordFillStatus: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case filled = 1
    case refusedNotOptedIn = 2
    case refusedNotReady = 3
    case refusedTargetChanged = 4
    case refusedViewOnly = 5
    case refusedAccessibilityDenied = 6
    case refusedExpiredOrReplay = 7
    case refusedRateLimited = 8
    case refusedBiometryFailed = 9
    case failedKeychainUnavailable = 10
    case failedInjection = 11

    public var label: String {
        switch self {
        case .filled:
            "filled"
        case .refusedNotOptedIn:
            "refused_not_opted_in"
        case .refusedNotReady:
            "refused_not_ready"
        case .refusedTargetChanged:
            "refused_target_changed"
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
        case .failedInjection:
            "failed_injection"
        }
    }
}

public struct PasswordFillResultPayload: Equatable, Hashable, Sendable {
    public let requestID: UUID
    public let status: PasswordFillStatus

    public init(requestID: UUID, status: PasswordFillStatus) {
        self.requestID = requestID
        self.status = status
    }
}

public enum PasswordFillMessage: Equatable, Hashable, Sendable {
    case state(PasswordFillStatePayload)
    case requestChallenge(requestID: UUID, target: PasswordFillTarget)
    case challenge(PasswordFillChallengePayload)
    case submitApproval(PasswordFillApprovalPayload)
    case result(PasswordFillResultPayload)

    public var isFromClient: Bool {
        switch self {
        case .requestChallenge, .submitApproval:
            true
        case .state, .challenge, .result:
            false
        }
    }
}

private enum PasswordFillMessageKind: UInt8 {
    case state = 1
    case requestChallenge = 2
    case challenge = 3
    case submitApproval = 4
    case result = 5
}

extension ControlMessage {
    static func encodePasswordFill(_ message: PasswordFillMessage, into writer: inout BinaryWriter) {
        writer.writeUInt8(Tag.passwordFill.rawValue)
        switch message {
        case let .state(state):
            writer.writeUInt8(PasswordFillMessageKind.state.rawValue)
            writer.writeBool(state.isEnabled)
            writer.writeBool(state.isConfigured)
            writer.writeBool(state.isSecureInputActive)
            writer.writeBool(state.activeAlertID != nil)
            if let alertID = state.activeAlertID {
                writer.writeUUID(alertID)
            }
        case let .requestChallenge(requestID, target):
            writer.writeUInt8(PasswordFillMessageKind.requestChallenge.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(target.rawValue)
        case let .challenge(challenge):
            writer.writeUInt8(PasswordFillMessageKind.challenge.rawValue)
            writer.writeUUID(challenge.requestID)
            writer.writeUUID(challenge.challengeID)
            writer.writeRawBytes(challenge.nonce)
            writer.writeUInt64(challenge.expiresAtUnixSeconds)
            writer.writeUInt8(challenge.target.rawValue)
        case let .submitApproval(approval):
            writer.writeUInt8(PasswordFillMessageKind.submitApproval.rawValue)
            writer.writeUUID(approval.requestID)
            writer.writeUUID(approval.challengeID)
            writer.writeRawBytes(approval.nonce)
            writer.writeUInt8(approval.biometricOutcome.rawValue)
        case let .result(result):
            writer.writeUInt8(PasswordFillMessageKind.result.rawValue)
            writer.writeUUID(result.requestID)
            writer.writeUInt8(result.status.rawValue)
        }
    }

    static func decodePasswordFill(_ reader: inout BinaryReader) throws(ProtocolError) -> PasswordFillMessage {
        let rawKind = try reader.readUInt8()
        guard let kind = PasswordFillMessageKind(rawValue: rawKind) else {
            throw .valueOutOfRange("unknown password fill message \(rawKind)")
        }
        return switch kind {
        case .state: try .state(decodePasswordFillState(&reader))
        case .requestChallenge: try decodePasswordFillChallengeRequest(&reader)
        case .challenge: try .challenge(decodePasswordFillChallenge(&reader))
        case .submitApproval: try .submitApproval(decodePasswordFillApproval(&reader))
        case .result: try .result(decodePasswordFillResult(&reader))
        }
    }

    private static func decodePasswordFillState(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> PasswordFillStatePayload {
        let isEnabled = try reader.readBool()
        let isConfigured = try reader.readBool()
        let isSecureInputActive = try reader.readBool()
        let activeAlertID = try reader.readBool() ? reader.readUUID() : nil
        return PasswordFillStatePayload(
            isEnabled: isEnabled,
            isConfigured: isConfigured,
            isSecureInputActive: isSecureInputActive,
            activeAlertID: activeAlertID
        )
    }

    private static func decodePasswordFillChallengeRequest(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> PasswordFillMessage {
        let requestID = try reader.readUUID()
        let rawTarget = try reader.readUInt8()
        guard let target = PasswordFillTarget(rawValue: rawTarget) else {
            throw .valueOutOfRange("unknown password fill target \(rawTarget)")
        }
        return .requestChallenge(requestID: requestID, target: target)
    }

    private static func decodePasswordFillChallenge(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> PasswordFillChallengePayload {
        let requestID = try reader.readUUID()
        let challengeID = try reader.readUUID()
        let nonce = try reader.readRawBytes(count: PasswordFillChallengePayload.nonceByteCount)
        let expiresAt = try reader.readUInt64()
        let rawTarget = try reader.readUInt8()
        guard let target = PasswordFillTarget(rawValue: rawTarget) else {
            throw .valueOutOfRange("unknown password fill target \(rawTarget)")
        }
        return try PasswordFillChallengePayload(
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            expiresAtUnixSeconds: expiresAt,
            target: target
        )
    }

    private static func decodePasswordFillApproval(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> PasswordFillApprovalPayload {
        let requestID = try reader.readUUID()
        let challengeID = try reader.readUUID()
        let nonce = try reader.readRawBytes(count: PasswordFillChallengePayload.nonceByteCount)
        let rawOutcome = try reader.readUInt8()
        guard let outcome = BiometricUnlockClientOutcome(rawValue: rawOutcome) else {
            throw .valueOutOfRange("unknown biometric unlock outcome \(rawOutcome)")
        }
        return try PasswordFillApprovalPayload(
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            biometricOutcome: outcome
        )
    }

    private static func decodePasswordFillResult(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> PasswordFillResultPayload {
        let requestID = try reader.readUUID()
        let rawStatus = try reader.readUInt8()
        guard let status = PasswordFillStatus(rawValue: rawStatus) else {
            throw .valueOutOfRange("unknown password fill status \(rawStatus)")
        }
        return PasswordFillResultPayload(requestID: requestID, status: status)
    }
}
