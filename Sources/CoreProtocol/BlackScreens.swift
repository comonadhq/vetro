import Foundation

public enum BlackScreensRefusal: UInt8, CaseIterable, Equatable, Sendable {
    case noControl = 1
    case sharingStopped = 2
    case noScreen = 3
    case screensStillShow = 4
}

public enum BlackScreensMessage: Equatable, Sendable {
    case set(requestID: UUID, isOn: Bool)
    case state(isOn: Bool)
    case refused(requestID: UUID, BlackScreensRefusal)

    public var isFromClient: Bool {
        switch self {
        case .set: true
        case .state, .refused: false
        }
    }
}

private enum BlackScreensMessageKind: UInt8 {
    case set = 1
    case state = 2
    case refused = 3
}

extension ControlMessage {
    func encodeBlackScreensMessage(_ writer: inout BinaryWriter) -> Bool {
        guard case let .blackScreens(message) = self else {
            return false
        }
        writer.writeUInt8(Tag.blackScreens.rawValue)
        switch message {
        case let .set(requestID, isOn):
            writer.writeUInt8(BlackScreensMessageKind.set.rawValue)
            writer.writeUUID(requestID)
            writer.writeBool(isOn)
        case let .state(isOn):
            writer.writeUInt8(BlackScreensMessageKind.state.rawValue)
            writer.writeBool(isOn)
        case let .refused(requestID, reason):
            writer.writeUInt8(BlackScreensMessageKind.refused.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(reason.rawValue)
        }
        return true
    }

    static func decodeBlackScreens(_ reader: inout BinaryReader) throws(ProtocolError) -> BlackScreensMessage {
        let rawKind = try reader.readUInt8()
        guard let kind = BlackScreensMessageKind(rawValue: rawKind) else {
            throw .valueOutOfRange("unknown black screens message \(rawKind)")
        }
        switch kind {
        case .set:
            return try .set(requestID: reader.readUUID(), isOn: reader.readBool())
        case .state:
            return try .state(isOn: reader.readBool())
        case .refused:
            let requestID = try reader.readUUID()
            let rawReason = try reader.readUInt8()
            guard let reason = BlackScreensRefusal(rawValue: rawReason) else {
                throw .valueOutOfRange("unknown black screens refusal \(rawReason)")
            }
            return .refused(requestID: requestID, reason)
        }
    }
}
