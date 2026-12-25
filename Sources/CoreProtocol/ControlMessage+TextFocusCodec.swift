extension ControlMessage {
    func encodeTextFocus(_ writer: inout BinaryWriter) -> Bool {
        guard case let .textFocus(focus) = self else {
            return false
        }
        writer.writeUInt8(Tag.textFocus.rawValue)
        writer.writeBool(focus != nil)
        guard let focus else {
            return true
        }
        writer.writeUInt32(focus.field)
        writer.writeBool(focus.isOneLine)
        writer.writeBool(focus.hasSelection)
        writer.writeBool(focus.cursor != nil)
        if let cursor = focus.cursor {
            writer.writeUInt64(cursor.surfaceRevision)
            for edge in [cursor.left, cursor.top, cursor.right, cursor.bottom] {
                writer.writeFloat(edge)
            }
        }
        return true
    }

    static func decodeTextFocus(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        guard tag == .textFocus else {
            return nil
        }
        guard try reader.readBool() else {
            return .textFocus(nil)
        }
        let field = try reader.readUInt32()
        let isOneLine = try reader.readBool()
        let hasSelection = try reader.readBool()
        let cursor = try reader.readBool() ? TextCursorPlace(
            surfaceRevision: reader.readUInt64(),
            left: reader.readFloat(),
            top: reader.readFloat(),
            right: reader.readFloat(),
            bottom: reader.readFloat()
        ) : nil
        return .textFocus(TextFocus(
            field: field,
            isOneLine: isOneLine,
            hasSelection: hasSelection,
            cursor: cursor
        ))
    }
}
