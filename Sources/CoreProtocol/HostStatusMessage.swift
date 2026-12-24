import Foundation

public enum HostStatusMessage: Equatable, Sendable {
    case ask(requestID: UUID)
    case reading(requestID: UUID, HostResourceSnapshot)
    case notReady(requestID: UUID)
}

private enum HostStatusKind: UInt8 {
    case ask = 1
    case reading = 2
    case notReady = 3
}

extension ControlMessage {
    static func encodeHostStatus(_ message: HostStatusMessage, into writer: inout BinaryWriter) {
        switch message {
        case let .ask(requestID):
            writer.writeUInt8(HostStatusKind.ask.rawValue)
            writer.writeUUID(requestID)
        case let .reading(requestID, snapshot):
            writer.writeUInt8(HostStatusKind.reading.rawValue)
            writer.writeUUID(requestID)
            encodeSnapshot(snapshot, into: &writer)
        case let .notReady(requestID):
            writer.writeUInt8(HostStatusKind.notReady.rawValue)
            writer.writeUUID(requestID)
        }
    }

    static func decodeHostStatus(_ reader: inout BinaryReader) throws(ProtocolError) -> HostStatusMessage {
        let raw = try reader.readUInt8()
        guard let kind = HostStatusKind(rawValue: raw) else {
            throw .valueOutOfRange("unknown host status kind \(raw)")
        }
        let requestID = try reader.readUUID()
        return switch kind {
        case .ask: .ask(requestID: requestID)
        case .reading: try .reading(requestID: requestID, decodeSnapshot(&reader))
        case .notReady: .notReady(requestID: requestID)
        }
    }

    static func encodeSnapshot(_ snapshot: HostResourceSnapshot, into writer: inout BinaryWriter) {
        writer.writeUInt16(snapshot.cpuUsagePermille)
        writer.writeUInt64(snapshot.memoryUsedBytes)
        writer.writeUInt64(snapshot.memoryAvailableBytes)
        writer.writeUInt64(snapshot.memoryTotalBytes)
        writer.writeUInt64(snapshot.diskAvailableBytes)
        writer.writeUInt64(snapshot.diskTotalBytes)
        writer.writeUInt64(snapshot.uptimeSeconds)
        writer.writeBool(snapshot.battery != nil)
        if let battery = snapshot.battery {
            writer.writeUInt8(battery.percent)
            writer.writeBool(battery.isCharging)
        }
    }

    static func decodeSnapshot(_ reader: inout BinaryReader) throws(ProtocolError) -> HostResourceSnapshot {
        try HostResourceSnapshot(
            cpuUsagePermille: reader.readUInt16(),
            memoryUsedBytes: reader.readUInt64(),
            memoryAvailableBytes: reader.readUInt64(),
            memoryTotalBytes: reader.readUInt64(),
            diskAvailableBytes: reader.readUInt64(),
            diskTotalBytes: reader.readUInt64(),
            uptimeSeconds: reader.readUInt64(),
            battery: reader.readBool()
                ? HostBatteryState(percent: reader.readUInt8(), isCharging: reader.readBool())
                : nil
        )
    }
}
