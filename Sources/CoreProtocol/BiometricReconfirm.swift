import Foundation

public enum BiometricReconfirmStatus: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case approved = 1
    case denied = 2
    case expired = 3
    case refusedScreenLocked = 4
    case refusedRateLimited = 5
    case refusedNotPaired = 6
    case refusedPending = 7

    public var label: String {
        switch self {
        case .approved:
            "approved"
        case .denied:
            "denied"
        case .expired:
            "expired"
        case .refusedScreenLocked:
            "refused_screen_locked"
        case .refusedRateLimited:
            "refused_rate_limited"
        case .refusedNotPaired:
            "refused_not_paired"
        case .refusedPending:
            "refused_pending"
        }
    }
}

public enum BiometricReconfirmMessage: Equatable, Hashable, Sendable {
    public static let promptLifetimeSeconds: UInt64 = 60
    public static let maxAttemptsPerMinute = 3

    case request(requestID: UUID)
    case cancel(requestID: UUID)
    case result(requestID: UUID, status: BiometricReconfirmStatus)

    public var isFromClient: Bool {
        switch self {
        case .request, .cancel:
            true
        case .result:
            false
        }
    }
}

private enum BiometricReconfirmMessageKind: UInt8 {
    case request = 1
    case cancel = 2
    case result = 3
}

extension ControlMessage {
    static func encodeBiometricReconfirm(_ message: BiometricReconfirmMessage, into writer: inout BinaryWriter) {
        writer.writeUInt8(Tag.biometricReconfirm.rawValue)
        switch message {
        case let .request(requestID):
            writer.writeUInt8(BiometricReconfirmMessageKind.request.rawValue)
            writer.writeUUID(requestID)
        case let .cancel(requestID):
            writer.writeUInt8(BiometricReconfirmMessageKind.cancel.rawValue)
            writer.writeUUID(requestID)
        case let .result(requestID, status):
            writer.writeUInt8(BiometricReconfirmMessageKind.result.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(status.rawValue)
        }
    }

    static func decodeBiometricReconfirm(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> BiometricReconfirmMessage {
        let rawKind = try reader.readUInt8()
        guard let kind = BiometricReconfirmMessageKind(rawValue: rawKind) else {
            throw .valueOutOfRange("unknown biometric reconfirm message \(rawKind)")
        }
        let requestID = try reader.readUUID()
        switch kind {
        case .request:
            return .request(requestID: requestID)
        case .cancel:
            return .cancel(requestID: requestID)
        case .result:
            let rawStatus = try reader.readUInt8()
            guard let status = BiometricReconfirmStatus(rawValue: rawStatus) else {
                throw .valueOutOfRange("unknown biometric reconfirm status \(rawStatus)")
            }
            return .result(requestID: requestID, status: status)
        }
    }
}
