import Foundation

extension ControlMessage {
    static func encodeHello(_ hello: HelloPayload, into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt8(Tag.hello.rawValue)
        writer.writeUInt16(hello.protocolVersion)
        try writer.writeString(hello.deviceName, maxBytes: maxNameBytes)
        writer.writeBool(hello.supportsHEVC)
        writer.writeUInt64(hello.features.rawValue)
    }

    static func decodeHello(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let version = try reader.readUInt16()
        guard version == Self.currentProtocolVersion else {
            throw .unsupportedProtocolVersion(version)
        }
        let deviceName = try reader.readString(maxBytes: Self.maxNameBytes)
        let supportsHEVC = try reader.readBool()
        let features = try ProtocolFeatureSet(rawValue: reader.readUInt64())
        return .hello(
            HelloPayload(
                protocolVersion: version,
                deviceName: deviceName,
                supportsHEVC: supportsHEVC,
                features: features
            )
        )
    }

    static func encodeWelcome(_ welcome: WelcomePayload, into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt8(Tag.welcome.rawValue)
        writer.writeUInt16(welcome.protocolVersion)
        try writer.writeString(welcome.hostName, maxBytes: maxNameBytes)
        try encodeDisplays(welcome.displays, into: &writer)
        writer.writeBool(welcome.inputEnabled)
        writer.writeUInt64(welcome.features.rawValue)
    }

    static func decodeWelcome(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let version = try reader.readUInt16()
        guard version == Self.currentProtocolVersion else {
            throw .unsupportedProtocolVersion(version)
        }
        let hostName = try reader.readString(maxBytes: Self.maxNameBytes)
        let displays = try decodeDisplays(&reader)
        let inputEnabled = try reader.readBool()
        let features = try ProtocolFeatureSet(rawValue: reader.readUInt64())
        return .welcome(
            WelcomePayload(
                protocolVersion: version,
                hostName: hostName,
                displays: displays,
                inputEnabled: inputEnabled,
                features: features
            )
        )
    }
}
