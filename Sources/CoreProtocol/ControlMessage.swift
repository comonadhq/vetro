import Foundation

public struct DisplayDescriptor: Equatable, Sendable {
    public let id: UInt32
    public let name: String
    public let width: UInt16
    public let height: UInt16
    public let scaleFactor: UInt8

    public init(id: UInt32, name: String, width: UInt16, height: UInt16, scaleFactor: UInt8) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.scaleFactor = scaleFactor
    }
}

public enum ControlMessage: Equatable, Sendable {
    public static let currentProtocolVersion: UInt16 = 1
    public static let maxDisplays = 16
    public static let maxNameBytes = 128
    public static let maxClipboardBytes = 32 * 1024
    public static let maxReasonBytes = 256

    case hello(protocolVersion: UInt16, deviceName: String, supportsHEVC: Bool)
    case welcome(protocolVersion: UInt16, hostName: String, displays: [DisplayDescriptor], inputEnabled: Bool)
    case selectDisplay(displayID: UInt32)
    case focusWindow(windowID: UInt32?)
    case setInputEnabled(Bool)
    case requestKeyframe
    case ping(timestampMs: UInt64)
    case pong(timestampMs: UInt64)
    case clipboardText(String)
    case revokeSession(reason: String)

    private enum Tag: UInt8 {
        case hello = 1
        case welcome = 2
        case selectDisplay = 3
        case focusWindow = 4
        case setInputEnabled = 5
        case requestKeyframe = 6
        case ping = 7
        case pong = 8
        case clipboardText = 9
        case revokeSession = 10
    }

    public func encode() throws(ProtocolError) -> Data {
        var writer = BinaryWriter()
        switch self {
        case let .hello(version, deviceName, supportsHEVC):
            writer.writeUInt8(Tag.hello.rawValue)
            writer.writeUInt16(version)
            try writer.writeString(deviceName, maxBytes: Self.maxNameBytes)
            writer.writeBool(supportsHEVC)
        case let .welcome(version, hostName, displays, inputEnabled):
            try encodeWelcome(
                version: version,
                hostName: hostName,
                displays: displays,
                inputEnabled: inputEnabled,
                into: &writer
            )
        case let .selectDisplay(displayID):
            writer.writeUInt8(Tag.selectDisplay.rawValue)
            writer.writeUInt32(displayID)
        case let .focusWindow(windowID):
            writer.writeUInt8(Tag.focusWindow.rawValue)
            writer.writeBool(windowID != nil)
            if let windowID {
                writer.writeUInt32(windowID)
            }
        case let .setInputEnabled(enabled):
            writer.writeUInt8(Tag.setInputEnabled.rawValue)
            writer.writeBool(enabled)
        case .requestKeyframe:
            writer.writeUInt8(Tag.requestKeyframe.rawValue)
        case let .ping(timestampMs):
            writer.writeUInt8(Tag.ping.rawValue)
            writer.writeUInt64(timestampMs)
        case let .pong(timestampMs):
            writer.writeUInt8(Tag.pong.rawValue)
            writer.writeUInt64(timestampMs)
        case let .clipboardText(text):
            writer.writeUInt8(Tag.clipboardText.rawValue)
            try writer.writeString(text, maxBytes: Self.maxClipboardBytes)
        case let .revokeSession(reason):
            writer.writeUInt8(Tag.revokeSession.rawValue)
            try writer.writeString(reason, maxBytes: Self.maxReasonBytes)
        }
        return writer.data
    }

    private func encodeWelcome(
        version: UInt16,
        hostName: String,
        displays: [DisplayDescriptor],
        inputEnabled: Bool,
        into writer: inout BinaryWriter
    ) throws(ProtocolError) {
        guard displays.count <= Self.maxDisplays else {
            throw .valueOutOfRange("display count exceeds \(Self.maxDisplays)")
        }
        writer.writeUInt8(Tag.welcome.rawValue)
        writer.writeUInt16(version)
        try writer.writeString(hostName, maxBytes: Self.maxNameBytes)
        writer.writeUInt8(UInt8(displays.count))
        for display in displays {
            writer.writeUInt32(display.id)
            try writer.writeString(display.name, maxBytes: Self.maxNameBytes)
            writer.writeUInt16(display.width)
            writer.writeUInt16(display.height)
            writer.writeUInt8(display.scaleFactor)
        }
        writer.writeBool(inputEnabled)
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var reader = BinaryReader(data)
        let rawTag = try reader.readUInt8()
        guard let tag = Tag(rawValue: rawTag) else {
            throw .unknownMessageTag(rawTag)
        }
        let message = try decodeBody(tag: tag, reader: &reader)
        try reader.ensureEmpty()
        return message
    }

    private static func decodeBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self {
        switch tag {
        case .hello:
            let version = try reader.readUInt16()
            let deviceName = try reader.readString(maxBytes: Self.maxNameBytes)
            let supportsHEVC = try reader.readBool()
            return .hello(protocolVersion: version, deviceName: deviceName, supportsHEVC: supportsHEVC)
        case .welcome:
            return try decodeWelcome(&reader)
        case .selectDisplay:
            return try .selectDisplay(displayID: reader.readUInt32())
        case .focusWindow:
            let hasWindow = try reader.readBool()
            let windowID = hasWindow ? try reader.readUInt32() : nil
            return .focusWindow(windowID: windowID)
        case .setInputEnabled:
            return try .setInputEnabled(reader.readBool())
        case .requestKeyframe:
            return .requestKeyframe
        case .ping:
            return try .ping(timestampMs: reader.readUInt64())
        case .pong:
            return try .pong(timestampMs: reader.readUInt64())
        case .clipboardText:
            return try .clipboardText(reader.readString(maxBytes: maxClipboardBytes))
        case .revokeSession:
            return try .revokeSession(reason: reader.readString(maxBytes: maxReasonBytes))
        }
    }

    private static func decodeWelcome(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let version = try reader.readUInt16()
        let hostName = try reader.readString(maxBytes: Self.maxNameBytes)
        let count = try Int(reader.readUInt8())
        guard count <= Self.maxDisplays else {
            throw .valueOutOfRange("display count exceeds \(Self.maxDisplays)")
        }
        var displays: [DisplayDescriptor] = []
        displays.reserveCapacity(count)
        for _ in 0 ..< count {
            let id = try reader.readUInt32()
            let name = try reader.readString(maxBytes: Self.maxNameBytes)
            let width = try reader.readUInt16()
            let height = try reader.readUInt16()
            let scale = try reader.readUInt8()
            displays.append(DisplayDescriptor(id: id, name: name, width: width, height: height, scaleFactor: scale))
        }
        let inputEnabled = try reader.readBool()
        return .welcome(protocolVersion: version, hostName: hostName, displays: displays, inputEnabled: inputEnabled)
    }
}
