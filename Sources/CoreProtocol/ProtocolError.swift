import Foundation

public enum ProtocolError: Error, Equatable, Sendable {
    case truncatedFrame
    case unknownChannel(UInt8)
    case payloadTooLarge(channel: ChannelKind, maxBytes: Int, actual: Int)
    case trailingBytes(Int)
    case unknownMessageTag(UInt8)
    case invalidUTF8
    case valueOutOfRange(String)
    case invalidState(expected: String, actual: String)
    case inputDisabledByHost
    case unsupportedProtocolVersion(UInt16)
}
