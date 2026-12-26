public enum TouchMessage: Equatable, Sendable {
    case kindQuestion(PointQuestion)
    case kindAnswer(number: UInt32, PointKind)
    case newClick

    enum Tag: UInt8 {
        case kindQuestion = 160
        case kindAnswer = 161
        case newClick = 162
    }

    var isSentByHost: Bool {
        switch self {
        case .kindAnswer: true
        case .kindQuestion, .newClick: false
        }
    }

    func encode(into writer: inout BinaryWriter) {
        switch self {
        case let .kindQuestion(question):
            writer.writeUInt8(Tag.kindQuestion.rawValue)
            writer.writeUInt32(question.number)
            writer.writeUInt64(question.surfaceRevision)
            writer.writeFloat(question.normalizedX)
            writer.writeFloat(question.normalizedY)
        case let .kindAnswer(number, kind):
            writer.writeUInt8(Tag.kindAnswer.rawValue)
            writer.writeUInt32(number)
            writer.writeUInt8(kind.rawValue)
        case .newClick:
            writer.writeUInt8(Tag.newClick.rawValue)
        }
    }

    static func decode(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self {
        switch tag {
        case .kindQuestion:
            return try .kindQuestion(PointQuestion(
                number: reader.readUInt32(),
                surfaceRevision: reader.readUInt64(),
                normalizedX: reader.readFloat(),
                normalizedY: reader.readFloat()
            ))
        case .kindAnswer:
            let number = try reader.readUInt32()
            let byte = try reader.readUInt8()
            guard number > 0, let kind = PointKind(rawValue: byte) else {
                throw .valueOutOfRange("unknown point answer \(number) with kind \(byte)")
            }
            return .kindAnswer(number: number, kind)
        case .newClick:
            return .newClick
        }
    }
}

extension ControlMessage {
    func encodeTouchMessage(_ writer: inout BinaryWriter) -> Bool {
        guard case let .touch(message) = self else {
            return false
        }
        message.encode(into: &writer)
        return true
    }
}
