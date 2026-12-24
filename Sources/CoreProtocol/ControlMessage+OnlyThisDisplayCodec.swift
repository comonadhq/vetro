extension ControlMessage {
    func encodeOnlyThisDisplayMessage(_ writer: inout BinaryWriter) -> Bool {
        switch self {
        case let .setOnlyThisDisplay(requestID, isOn):
            writer.writeUInt8(Tag.setOnlyThisDisplay.rawValue)
            writer.writeUUID(requestID)
            writer.writeBool(isOn)
        case let .onlyThisDisplayState(isOn):
            writer.writeUInt8(Tag.onlyThisDisplayState.rawValue)
            writer.writeBool(isOn)
        default:
            return false
        }
        return true
    }

    static func decodeOnlyThisDisplayBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .setOnlyThisDisplay:
            try .setOnlyThisDisplay(requestID: reader.readUUID(), isOn: reader.readBool())
        case .onlyThisDisplayState:
            try .onlyThisDisplayState(isOn: reader.readBool())
        default:
            nil
        }
    }
}
