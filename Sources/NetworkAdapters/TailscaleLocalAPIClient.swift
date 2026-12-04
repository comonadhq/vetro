import Darwin
import Foundation
import Network
import TransportCore

public enum TailscaleAddressClassifier {
    public static func normalizeIPAddress(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2 {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        if let zoneIndex = trimmed.firstIndex(of: "%") {
            trimmed = String(trimmed[..<zoneIndex])
        }
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2 {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        let lower = trimmed.lowercased()
        if let ipv6Bytes = parseIPv6Bytes(lower),
           let mappedIPv4 = extractIPv4MappedBytes(from: ipv6Bytes) {
            return formatIPv4(mappedIPv4)
        }
        return lower
    }

    public static func isTailscaleIPAddress(_ raw: String) -> Bool {
        let normalized = normalizeIPAddress(raw)
        if let ipv4 = parseIPv4UInt32(normalized) {
            return (ipv4 & 0xFFC0_0000) == 0x6440_0000
        }
        if let ipv6Bytes = parseIPv6Bytes(normalized) {
            return isTailscaleIPv6Prefix(ipv6Bytes)
        }
        return false
    }

    public static func isTailscaleIPv4Address(_ raw: String) -> Bool {
        let normalized = normalizeIPAddress(raw)
        guard let ipv4 = parseIPv4UInt32(normalized) else {
            return false
        }
        return (ipv4 & 0xFFC0_0000) == 0x6440_0000
    }

    public static func extractRemoteIPAddress(from endpoint: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = endpoint else {
            return nil
        }
        switch host {
        case let .ipv4(address):
            let bytes = Array(address.rawValue)
            guard bytes.count == 4 else {
                return nil
            }
            return formatIPv4(bytes)
        case let .ipv6(address):
            let bytes = Array(address.rawValue)
            guard bytes.count == 16 else {
                return nil
            }
            if let mapped = extractIPv4MappedBytes(from: bytes) {
                return formatIPv4(mapped)
            }
            return formatIPv6(bytes)
        case let .name(name, _):
            let normalized = normalizeIPAddress(name)
            return normalized.isEmpty ? nil : normalized
        @unknown default:
            return nil
        }
    }

    private static func parseIPv4UInt32(_ address: String) -> UInt32? {
        var addr = in_addr()
        let result = address.withCString { cString in
            inet_pton(AF_INET, cString, &addr)
        }
        guard result == 1 else {
            return nil
        }
        return UInt32(bigEndian: addr.s_addr)
    }

    private static func parseIPv6Bytes(_ address: String) -> [UInt8]? {
        var addr = in6_addr()
        let result = address.withCString { cString in
            inet_pton(AF_INET6, cString, &addr)
        }
        guard result == 1 else {
            return nil
        }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }

    private static func extractIPv4MappedBytes(from ipv6Bytes: [UInt8]) -> [UInt8]? {
        guard ipv6Bytes.count == 16 else {
            return nil
        }
        for index in 0 ..< 10 where ipv6Bytes[index] != 0 {
            return nil
        }
        guard ipv6Bytes[10] == 0xFF, ipv6Bytes[11] == 0xFF else {
            return nil
        }
        return Array(ipv6Bytes[12 ..< 16])
    }

    private static func isTailscaleIPv6Prefix(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else {
            return false
        }
        return bytes[0] == 0xFD
            && bytes[1] == 0x7A
            && bytes[2] == 0x11
            && bytes[3] == 0x5C
            && bytes[4] == 0xA1
            && bytes[5] == 0xE0
    }

    private static func formatIPv4(_ bytes: [UInt8]) -> String {
        "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
    }

    private static func formatIPv6(_ bytes: [UInt8]) -> String? {
        var addr = in6_addr()
        withUnsafeMutableBytes(of: &addr) { dest in
            for index in 0 ..< min(16, bytes.count) {
                dest[index] = bytes[index]
            }
        }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &addr, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil else {
            return nil
        }
        let utf8 = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(bytes: utf8, encoding: .utf8)?.lowercased()
    }
}

public protocol TailnetPeerVerifier: Sendable {
    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity
}
