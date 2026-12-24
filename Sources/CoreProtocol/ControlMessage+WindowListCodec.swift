import Foundation

extension ControlMessage {
    static func encodeWindowIdentity(_ identity: WindowIdentity, into writer: inout BinaryWriter) {
        writer.writeUInt32(identity.windowID)
        writer.writeInt32(identity.ownerPID)
        writer.writeUInt64(identity.catalogRevision)
    }

    static func decodeWindowIdentity(_ reader: inout BinaryReader) throws(ProtocolError) -> WindowIdentity {
        let windowID = try reader.readUInt32()
        let ownerPID = try reader.readInt32()
        let catalogRevision = try reader.readUInt64()
        return try WindowIdentity(windowID: windowID, ownerPID: ownerPID, catalogRevision: catalogRevision)
    }

    static func encodeWindowList(
        _ requestID: UUID,
        _ catalogRevision: UInt64,
        _ windows: [WindowDescriptor],
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        guard catalogRevision > 0 else {
            throw .valueOutOfRange("catalog revision must be positive")
        }
        guard windows.count <= maxWindows else {
            throw .valueOutOfRange("window count exceeds \(maxWindows)")
        }
        writer.writeUInt8(Tag.windowList.rawValue)
        writer.writeUUID(requestID)
        writer.writeUInt64(catalogRevision)
        writer.writeUInt8(UInt8(windows.count))
        for window in windows {
            encodeWindowIdentity(window.identity, into: &writer)
            try writer.writeString(window.title, maxBytes: WindowDescriptor.maxTitleBytes)
            try writer.writeString(window.applicationName, maxBytes: WindowDescriptor.maxApplicationNameBytes)
            writer.writeBool(window.bundleID != nil)
            if let bundleID = window.bundleID {
                try writer.writeString(bundleID, maxBytes: WindowDescriptor.maxBundleIDBytes)
            }
            writer.writeUInt8(window.availability.rawValue)
        }
    }

    static func decodeWindowList(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let requestID = try reader.readUUID()
        let catalogRevision = try reader.readUInt64()
        guard catalogRevision > 0 else {
            throw .valueOutOfRange("catalog revision must be positive")
        }
        let count = try Int(reader.readUInt8())
        guard count <= Self.maxWindows else {
            throw .valueOutOfRange("window count exceeds \(Self.maxWindows)")
        }
        var windows: [WindowDescriptor] = []
        windows.reserveCapacity(count)
        for _ in 0 ..< count {
            let identity = try decodeWindowIdentity(&reader)
            let title = try reader.readString(maxBytes: WindowDescriptor.maxTitleBytes)
            let appName = try reader.readString(maxBytes: WindowDescriptor.maxApplicationNameBytes)
            let bundleID = try reader.readBool()
                ? reader.readString(maxBytes: WindowDescriptor.maxBundleIDBytes)
                : nil
            let rawAvailability = try reader.readUInt8()
            guard let availability = WindowAvailability(rawValue: rawAvailability) else {
                throw .valueOutOfRange("unknown window availability \(rawAvailability)")
            }
            try windows.append(WindowDescriptor(
                identity: identity,
                title: title,
                applicationName: appName,
                bundleID: bundleID,
                availability: availability
            ))
        }
        return .windowList(requestID: requestID, catalogRevision: catalogRevision, windows: windows)
    }
}
