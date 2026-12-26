import Foundation

private enum OpenAppsMessageKind: UInt8 {
    case list = 1
    case apps = 2
    case quit = 3
    case quitResult = 4
    case refused = 5
}

extension ControlMessage {
    static func encodeOpenApps(_ message: OpenAppsMessage, into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt8(Tag.openApps.rawValue)
        switch message {
        case let .list(requestID):
            writer.writeUInt8(OpenAppsMessageKind.list.rawValue)
            writer.writeUUID(requestID)
        case let .apps(requestID, list):
            writer.writeUInt8(OpenAppsMessageKind.apps.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(UInt8(list.apps.count))
            for app in list.apps {
                writer.writeInt32(app.processID)
                try writer.writeString(app.name, maxBytes: CareWireLimits.maxAppNameBytes)
                writer.writeBool(app.bundleID != nil)
                if let bundleID = app.bundleID {
                    try writer.writeString(bundleID, maxBytes: CareWireLimits.maxBundleIDBytes)
                }
                writer.writeUInt64(app.memoryBytes)
                writer.writeBool(app.canQuit)
            }
        case let .quit(requestID, processID):
            writer.writeUInt8(OpenAppsMessageKind.quit.rawValue)
            writer.writeUUID(requestID)
            writer.writeInt32(processID)
        case let .quitResult(requestID, outcome):
            writer.writeUInt8(OpenAppsMessageKind.quitResult.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(outcome.rawValue)
        case let .refused(requestID, status):
            writer.writeUInt8(OpenAppsMessageKind.refused.rawValue)
            writer.writeUUID(requestID)
            writer.writeUInt8(status.rawValue)
        }
    }

    static func decodeOpenApps(_ reader: inout BinaryReader) throws(ProtocolError) -> OpenAppsMessage {
        let raw = try reader.readUInt8()
        guard let kind = OpenAppsMessageKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown open apps message \(raw)")
        }
        let requestID = try reader.readUUID()
        switch kind {
        case .list:
            return .list(requestID: requestID)
        case .apps:
            return try .apps(requestID: requestID, decodeOpenAppList(&reader))
        case .quit:
            return try .quit(requestID: requestID, processID: reader.readInt32())
        case .quitResult:
            let rawOutcome = try reader.readUInt8()
            guard let outcome = OpenAppQuitOutcome(rawValue: rawOutcome) else {
                throw .valueOutOfRange("unknown quit outcome \(rawOutcome)")
            }
            return .quitResult(requestID: requestID, outcome)
        case .refused:
            return try .refused(requestID: requestID, decodeCareStatus(&reader))
        }
    }

    private static func decodeOpenAppList(_ reader: inout BinaryReader) throws(ProtocolError) -> OpenAppList {
        let count = try Int(reader.readUInt8())
        guard count <= OpenAppWireLimits.maxApps else {
            throw .valueOutOfRange("too many open apps")
        }
        var apps: [OpenApp] = []
        for _ in 0 ..< count {
            let processID = try reader.readInt32()
            let name = try reader.readString(maxBytes: CareWireLimits.maxAppNameBytes)
            let bundleID = try reader.readBool() ? reader.readString(maxBytes: CareWireLimits.maxBundleIDBytes) : nil
            try apps.append(OpenApp(
                processID: processID,
                name: name,
                bundleID: bundleID,
                memoryBytes: reader.readUInt64(),
                canQuit: reader.readBool()
            ))
        }
        return try OpenAppList(apps)
    }
}
