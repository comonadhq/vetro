extension ControlMessage {
    func encodeTextFocus(_ writer: inout BinaryWriter) -> Bool {
        guard case let .textFocus(focus) = self else {
            return false
        }
        if let focus, focus.isPassword {
            writer.writeUInt8(Tag.passwordTextFocus.rawValue)
            Self.encodeTextFocusBody(focus, into: &writer)
            return true
        }
        writer.writeUInt8(Tag.textFocus.rawValue)
        writer.writeBool(focus != nil)
        guard let focus else {
            return true
        }
        Self.encodeTextFocusBody(focus, into: &writer)
        return true
    }

    static func decodeTextFocus(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        switch tag {
        case .textFocus:
            guard try reader.readBool() else {
                return .textFocus(nil)
            }
            return try .textFocus(decodeTextFocusBody(&reader, isPassword: false))
        case .passwordTextFocus:
            return try .textFocus(decodeTextFocusBody(&reader, isPassword: true))
        default:
            return nil
        }
    }

    private static func encodeTextFocusBody(_ focus: TextFocus, into writer: inout BinaryWriter) {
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
    }

    private static func decodeTextFocusBody(
        _ reader: inout BinaryReader,
        isPassword: Bool
    ) throws(ProtocolError) -> TextFocus {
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
        return TextFocus(
            field: field,
            isOneLine: isOneLine,
            hasSelection: hasSelection,
            isPassword: isPassword,
            cursor: cursor
        )
    }
}
