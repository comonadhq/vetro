import Foundation

private enum ApprovalSubjectKind: UInt8 {
    case test = 1
    case agentCommand = 2
    case askStep = 3
    case macPrompt = 4
}

extension ControlMessage {
    func encodeApprovalMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case let .approvalRequest(request):
            writer.writeUInt8(Tag.approvalRequest.rawValue)
            writer.writeUUID(request.id)
            writer.writeRawBytes(request.nonce)
            writer.writeUInt8(request.secondsLeft)
            try Self.encodeApprovalSubject(request.subject, into: &writer)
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
            return try encodeJobMessage(&writer)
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
            return try decodeJobBody(tag: tag, reader: &reader)
        }
    }

    private static func encodeApprovalSubject(
        _ subject: ApprovalSubject,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        switch subject {
        case .test:
            writer.writeUInt8(ApprovalSubjectKind.test.rawValue)
        case let .agentCommand(request):
            writer.writeUInt8(ApprovalSubjectKind.agentCommand.rawValue)
            try writer.writeString(request.folder, maxBytes: AgentCommand.maxFolderBytes)
            try writer.writeString(request.command, maxBytes: AgentCommand.maxCommandBytes)
        case let .askStep(step):
            writer.writeUInt8(ApprovalSubjectKind.askStep.rawValue)
            try encodeAskStep(step, into: &writer)
        case let .macPrompt(approval):
            writer.writeUInt8(ApprovalSubjectKind.macPrompt.rawValue)
            writer.writeUInt8(approval.prompt.rawValue)
            try writer.writeString(approval.title, maxBytes: MacPromptApproval.maxTitleBytes)
            try writer.writeString(approval.message, maxBytes: MacPromptApproval.maxMessageBytes)
            try writer.writeString(approval.allowLabel, maxBytes: MacPromptApproval.maxButtonLabelBytes)
            try writer.writeString(approval.denyLabel, maxBytes: MacPromptApproval.maxButtonLabelBytes)
        }
    }

    private static func decodeApprovalSubject(_ reader: inout BinaryReader) throws(ProtocolError) -> ApprovalSubject {
        let raw = try reader.readUInt8()
        guard let kind = ApprovalSubjectKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown approval subject \(raw)")
        }
        return switch kind {
        case .test: .test
        case .agentCommand:
            try .agentCommand(AgentCommand(
                folder: reader.readString(maxBytes: AgentCommand.maxFolderBytes),
                command: reader.readString(maxBytes: AgentCommand.maxCommandBytes)
            ))
        case .askStep:
            try .askStep(decodeAskStep(&reader))
        case .macPrompt:
            try .macPrompt(decodeMacPromptApproval(&reader))
        }
    }

    private static func decodeMacPromptApproval(
        _ reader: inout BinaryReader
    ) throws(ProtocolError) -> MacPromptApproval {
        let rawPrompt = try reader.readUInt8()
        guard let prompt = MacPrompt(rawValue: rawPrompt) else {
            throw .valueOutOfRange("unknown Mac prompt \(rawPrompt)")
        }
        return try MacPromptApproval(
            prompt: prompt,
            title: reader.readString(maxBytes: MacPromptApproval.maxTitleBytes),
            message: reader.readString(maxBytes: MacPromptApproval.maxMessageBytes),
            allowLabel: reader.readString(maxBytes: MacPromptApproval.maxButtonLabelBytes),
            denyLabel: reader.readString(maxBytes: MacPromptApproval.maxButtonLabelBytes)
        )
    }
}
