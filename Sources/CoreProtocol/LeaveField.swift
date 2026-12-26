import Foundation

public enum LeaveFieldResult: UInt8, CaseIterable, Equatable, Sendable {
    case left = 1
    case stillOpen = 2
    case notAllowedNow = 3
}

public enum LeaveFieldMessage: Equatable, Sendable {
    case leave(number: UInt32)
    case ended(number: UInt32, LeaveFieldResult)

    public var isFromClient: Bool {
        switch self {
        case .leave: true
        case .ended: false
        }
    }
}

private enum LeaveFieldMessageKind: UInt8 {
    case leave = 1
    case ended = 2
}

extension ControlMessage {
    static func encodeLeaveField(_ message: LeaveFieldMessage, into writer: inout BinaryWriter) {
        writer.writeUInt8(Tag.leaveField.rawValue)
        switch message {
        case let .leave(number):
            writer.writeUInt8(LeaveFieldMessageKind.leave.rawValue)
            writer.writeUInt32(number)
        case let .ended(number, result):
            writer.writeUInt8(LeaveFieldMessageKind.ended.rawValue)
            writer.writeUInt32(number)
            writer.writeUInt8(result.rawValue)
        }
    }

    static func decodeLeaveField(_ reader: inout BinaryReader) throws(ProtocolError) -> LeaveFieldMessage {
        let rawKind = try reader.readUInt8()
        guard let kind = LeaveFieldMessageKind(rawValue: rawKind) else {
            throw .valueOutOfRange("unknown leave field message \(rawKind)")
        }
        let number = try reader.readUInt32()
        guard kind == .ended else {
            return .leave(number: number)
        }
        let rawResult = try reader.readUInt8()
        guard let result = LeaveFieldResult(rawValue: rawResult) else {
            throw .valueOutOfRange("unknown leave field result \(rawResult)")
        }
        return .ended(number: number, result)
    }
}
