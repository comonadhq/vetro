import Foundation

private enum ApprovalSubjectKind: UInt8 {
    case test = 1
}

extension ControlMessage {
    func encodeApprovalMessage(_ writer: inout BinaryWriter) -> Bool {
        switch self {
        case let .approvalRequest(request):
            writer.writeUInt8(Tag.approvalRequest.rawValue)
            writer.writeUUID(request.id)
            writer.writeRawBytes(request.nonce)
            writer.writeUInt8(request.secondsLeft)
            Self.encodeApprovalSubject(request.subject, into: &writer)
        case let .approvalAnswer(answer):
            writer.writeUInt8(Tag.approvalAnswer.rawValue)
            writer.writeUUID(answer.id)
            writer.writeRawBytes(answer.nonce)
            writer.writeUInt8(answer.decision.rawValue)
        case let .approvalEnded(id, end):
            writer.writeUInt8(Tag.approvalEnded.rawValue)
            writer.writeUUID(id)
            writer.writeUInt8(end.rawValue)
        default:
            return false
        }
        return true
    }

    static func decodeApprovalBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .approvalRequest:
            return try .approvalRequest(ApprovalRequest(
                id: reader.readUUID(),
                nonce: reader.readRawBytes(count: ApprovalRequest.nonceByteCount),
                secondsLeft: reader.readUInt8(),
                subject: decodeApprovalSubject(&reader)
            ))
        case .approvalAnswer:
            let id = try reader.readUUID()
            let nonce = try reader.readRawBytes(count: ApprovalRequest.nonceByteCount)
            let raw = try reader.readUInt8()
            guard let decision = ApprovalDecision(rawValue: raw) else {
                throw .valueOutOfRange("unknown approval decision \(raw)")
            }
            return try .approvalAnswer(ApprovalAnswer(id: id, nonce: nonce, decision: decision))
        case .approvalEnded:
            let id = try reader.readUUID()
            let raw = try reader.readUInt8()
            guard let end = ApprovalEnd(rawValue: raw) else {
                throw .valueOutOfRange("unknown approval end \(raw)")
            }
            return .approvalEnded(id: id, end)
        default:
            return nil
        }
    }

    private static func encodeApprovalSubject(_ subject: ApprovalSubject, into writer: inout BinaryWriter) {
        switch subject {
        case .test:
            writer.writeUInt8(ApprovalSubjectKind.test.rawValue)
        }
    }

    private static func decodeApprovalSubject(_ reader: inout BinaryReader) throws(ProtocolError) -> ApprovalSubject {
        let raw = try reader.readUInt8()
        guard let kind = ApprovalSubjectKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown approval subject \(raw)")
        }
        return switch kind {
        case .test: .test
        }
    }
}
