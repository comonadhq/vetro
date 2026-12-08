import Foundation

extension ControlMessage {
    func encodeClipboardAndShortcutMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        switch self {
        case let .clipboardFromHost(revision, text):
            guard revision > 0 else {
                throw .valueOutOfRange("clipboard revision must be positive")
            }
            writer.writeUInt8(Tag.clipboardFromHost.rawValue)
            writer.writeUInt64(revision)
            try writer.writeString(text, maxBytes: Self.maxClipboardBytes)
        case let .setClipboardSync(enabled):
            writer.writeUInt8(Tag.setClipboardSync.rawValue)
            writer.writeBool(enabled)
        case let .clipboardPush(requestID, text):
            writer.writeUInt8(Tag.clipboardPush.rawValue)
            writer.writeUUID(requestID)
            try writer.writeString(text, maxBytes: Self.maxClipboardBytes)
        case let .clipboardPushResult(requestID, result):
            writer.writeUInt8(Tag.clipboardPushResult.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(result.rawValue)
        case let .frontmostApp(bundleID):
            writer.writeUInt8(Tag.frontmostApp.rawValue)
            writer.writeBool(bundleID != nil)
            if let bundleID {
                try writer.writeString(bundleID.value, maxBytes: FrontmostAppBundleID.maxBytes)
            }
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .audioState, .fileTransfer:
            return false
        }
        return true
    }

    static func decodeClipboardAndShortcutBody(
        tag: Tag,
        reader: inout BinaryReader
    ) throws(ProtocolError) -> Self? {
        switch tag {
        case .clipboardFromHost:
            let revision = try reader.readUInt64()
            guard revision > 0 else {
                throw .valueOutOfRange("clipboard revision must be positive")
            }
            let text = try reader.readString(maxBytes: maxClipboardBytes)
            return .clipboardFromHost(revision: revision, text: text)
        case .setClipboardSync:
            return try .setClipboardSync(reader.readBool())
        case .clipboardPush:
            let requestID = try reader.readUUID()
            let text = try reader.readString(maxBytes: maxClipboardBytes)
            return .clipboardPush(requestID: requestID, text: text)
        case .clipboardPushResult:
            let requestID = try reader.readUUID()
            let raw = try reader.readUInt8()
            guard let result = ClipboardPushResult(rawValue: raw) else {
                throw .valueOutOfRange("unknown clipboard push result \(raw)")
            }
            return .clipboardPushResult(requestID: requestID, result)
        case .frontmostApp:
            guard try reader.readBool() else {
                return .frontmostApp(nil)
            }
            let rawBundle = try reader.readString(maxBytes: FrontmostAppBundleID.maxBytes)
            return try .frontmostApp(FrontmostAppBundleID(rawBundle))
        case .hello, .welcome, .selectDisplay, .focusWindow, .setInputEnabled, .requestKeyframe,
             .ping, .pong, .revokeSession, .configureVirtualDisplay, .displaysUpdated,
             .listWindows, .windowList, .surfaceChanged, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .audioState, .fileTransfer:
            return nil
        }
    }
}
