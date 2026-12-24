import Foundation

public struct MACAddress: Equatable, Hashable, Codable, Sendable {
    public static let byteCount = 6

    public let rawBytes: Data

    public init(bytes: Data) throws(ProtocolError) {
        guard bytes.count == Self.byteCount else {
            throw .valueOutOfRange("MAC address must be \(Self.byteCount) bytes")
        }
        let octets = Array(bytes)
        guard octets.contains(where: { $0 != 0 }) else {
            throw .valueOutOfRange("MAC address cannot be all zeros")
        }
        guard (octets[0] & 0x01) == 0 else {
            throw .valueOutOfRange("MAC address must be unicast")
        }
        rawBytes = Data(octets)
    }

    public init(parsing string: String) throws(ProtocolError) {
        let utf8 = Array(string.utf8)
        guard utf8.count == 17 else {
            throw .valueOutOfRange("MAC address must be 17 ASCII characters")
        }
        let separator = utf8[2]
        guard separator == UInt8(ascii: ":") || separator == UInt8(ascii: "-") else {
            throw .valueOutOfRange("MAC address must use : or - separators")
        }
        var octets: [UInt8] = []
        octets.reserveCapacity(Self.byteCount)
        for index in 0 ..< Self.byteCount {
            let offset = index * 3
            if index > 0, utf8[offset - 1] != separator {
                throw .valueOutOfRange("MAC address uses mixed separators")
            }
            guard let high = Self.hexNibble(utf8[offset]),
                  let low = Self.hexNibble(utf8[offset + 1])
            else {
                throw .valueOutOfRange("MAC address contains non-hex characters")
            }
            octets.append((high << 4) | low)
        }
        try self.init(bytes: Data(octets))
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        try self.init(parsing: string)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(canonicalString)
    }

    public var canonicalString: String {
        let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(17)
        for (index, byte) in rawBytes.enumerated() {
            if index > 0 {
                output.append(UInt8(ascii: ":"))
            }
            output.append(hexDigits[Int(byte >> 4)])
            output.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(output.map { Character(UnicodeScalar($0)) })
    }

    private static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"):
            byte - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"):
            byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"):
            byte - UInt8(ascii: "A") + 10
        default:
            nil
        }
    }
}

public struct HostWakeInfo: Equatable, Hashable, Sendable {
    public static let maxMACAddresses = 4

    public let macAddresses: [MACAddress]

    public static func firstUniqueAddresses(in candidates: some Sequence<MACAddress>) -> [MACAddress] {
        var unique: [MACAddress] = []
        for address in candidates where unique.count < maxMACAddresses && !unique.contains(address) {
            unique.append(address)
        }
        return unique
    }

    public init(macAddresses: [MACAddress]) throws(ProtocolError) {
        guard !macAddresses.isEmpty else {
            throw .valueOutOfRange("hostWakeInfo requires at least 1 MAC address")
        }
        guard macAddresses.count <= Self.maxMACAddresses else {
            throw .valueOutOfRange("hostWakeInfo exceeds \(Self.maxMACAddresses) MAC addresses")
        }
        var seen: Set<MACAddress> = []
        for address in macAddresses {
            guard seen.insert(address).inserted else {
                throw .valueOutOfRange("hostWakeInfo contains duplicate MAC addresses")
            }
        }
        self.macAddresses = macAddresses
    }
}

public enum WakeOnLANPacket {
    public static let syncByteCount = 6
    public static let repeatCount = 16
    public static let byteCount = syncByteCount + (repeatCount * MACAddress.byteCount)
    public static let defaultPort: UInt16 = 9

    public static func buildMagicPacket(for macAddress: MACAddress) -> Data {
        var packet = Data()
        packet.reserveCapacity(byteCount)
        packet.append(contentsOf: repeatElement(UInt8(0xFF), count: syncByteCount))
        for _ in 0 ..< repeatCount {
            packet.append(macAddress.rawBytes)
        }
        return packet
    }

    public static func parseMagicPacket(_ data: Data) -> MACAddress? {
        guard data.count == byteCount else {
            return nil
        }
        let bytes = Array(data)
        for index in 0 ..< syncByteCount where bytes[index] != 0xFF {
            return nil
        }
        let firstMAC = Array(bytes[syncByteCount ..< (syncByteCount + MACAddress.byteCount)])
        for repetition in 1 ..< repeatCount {
            let start = syncByteCount + repetition * MACAddress.byteCount
            for offset in 0 ..< MACAddress.byteCount where bytes[start + offset] != firstMAC[offset] {
                return nil
            }
        }
        return try? MACAddress(bytes: Data(firstMAC))
    }
}
