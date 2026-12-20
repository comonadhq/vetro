import CoreProtocol
import Darwin
import Foundation

public struct LocalIPv4BroadcastInterface: Equatable, Sendable {
    public let interfaceName: String
    public let ipv4Address: String
    public let netmask: String
    public let isLoopback: Bool
    public let isUpAndRunning: Bool
    public let isBroadcastCapable: Bool
    public let isPointToPoint: Bool

    public init(
        interfaceName: String,
        ipv4Address: String,
        netmask: String,
        isLoopback: Bool,
        isUpAndRunning: Bool,
        isBroadcastCapable: Bool = true,
        isPointToPoint: Bool = false
    ) {
        self.interfaceName = interfaceName
        self.ipv4Address = ipv4Address
        self.netmask = netmask
        self.isLoopback = isLoopback
        self.isUpAndRunning = isUpAndRunning
        self.isBroadcastCapable = isBroadcastCapable
        self.isPointToPoint = isPointToPoint
    }
}

public enum WakeOnLANBroadcastTargets {
    public static let limitedBroadcastAddress = "255.255.255.255"

    public static func compute(from interfaces: [LocalIPv4BroadcastInterface]) -> [String] {
        var targets: [String] = []
        var seen: Set<String> = []
        for entry in interfaces {
            guard isPhysicalLANInterfaceName(entry.interfaceName),
                  entry.isUpAndRunning,
                  !entry.isLoopback,
                  entry.isBroadcastCapable,
                  !entry.isPointToPoint,
                  !entry.ipv4Address.hasPrefix("127."),
                  !entry.ipv4Address.hasPrefix("169.254."),
                  !TailscaleAddressClassifier.isTailscaleIPv4Address(entry.ipv4Address),
                  let directed = directedBroadcastAddress(ip: entry.ipv4Address, netmask: entry.netmask)
            else {
                continue
            }
            if seen.insert(directed).inserted {
                targets.append(directed)
            }
        }
        guard !targets.isEmpty else {
            return []
        }
        if seen.insert(limitedBroadcastAddress).inserted {
            targets.append(limitedBroadcastAddress)
        }
        return targets
    }

    public static func isPhysicalLANInterfaceName(_ name: String) -> Bool {
        guard name.hasPrefix("en"), name.count > 2 else {
            return false
        }
        return name.dropFirst(2).allSatisfy(\.isASCII) && name.dropFirst(2).allSatisfy(\.isNumber)
    }

    public static func liveTargets() -> [String] {
        compute(from: enumerateActiveIPv4Interfaces())
    }

    public static func hasActiveLocalIPv4Interface() -> Bool {
        !liveTargets().isEmpty
    }

    private static func directedBroadcastAddress(ip: String, netmask: String) -> String? {
        guard let ipValue = parseIPv4HostOrder(ip),
              let maskValue = parseIPv4HostOrder(netmask),
              maskValue != 0,
              maskValue != 0xFFFF_FFFF
        else {
            return nil
        }
        let broadcast = (ipValue & maskValue) | ~maskValue
        return formatIPv4HostOrder(broadcast)
    }

    private static func parseIPv4HostOrder(_ string: String) -> UInt32? {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else {
            return nil
        }
        var value: UInt32 = 0
        for part in parts {
            guard let octet = UInt8(part) else {
                return nil
            }
            value = (value << 8) | UInt32(octet)
        }
        return value
    }

    private static func formatIPv4HostOrder(_ value: UInt32) -> String {
        "\((value >> 24) & 0xFF).\((value >> 16) & 0xFF).\((value >> 8) & 0xFF).\(value & 0xFF)"
    }

    private static func enumerateActiveIPv4Interfaces() -> [LocalIPv4BroadcastInterface] {
        var interfaceList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaceList) == 0, let first = interfaceList else {
            return []
        }
        defer { freeifaddrs(interfaceList) }

        var results: [LocalIPv4BroadcastInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let entry = current.pointee
            cursor = entry.ifa_next
            guard let addr = entry.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  let maskAddr = entry.ifa_netmask,
                  maskAddr.pointee.sa_family == UInt8(AF_INET),
                  let ipv4 = ipv4String(from: addr),
                  let netmask = ipv4String(from: maskAddr)
            else {
                continue
            }
            let flags = Int32(entry.ifa_flags)
            results.append(
                LocalIPv4BroadcastInterface(
                    interfaceName: String(cString: entry.ifa_name),
                    ipv4Address: ipv4,
                    netmask: netmask,
                    isLoopback: (flags & IFF_LOOPBACK) != 0,
                    isUpAndRunning: (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0,
                    isBroadcastCapable: (flags & IFF_BROADCAST) != 0,
                    isPointToPoint: (flags & IFF_POINTOPOINT) != 0
                )
            )
        }
        return results
    }

    private static func ipv4String(from addr: UnsafeMutablePointer<sockaddr>) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        return addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sinPtr in
            var sinAddr = sinPtr.pointee.sin_addr
            guard inet_ntop(AF_INET, &sinAddr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                return nil
            }
            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let text = String(bytes: bytes, encoding: .utf8)
            return text?.isEmpty == false ? text : nil
        }
    }
}

public enum WakeOnLANBroadcastError: Error, Equatable, Sendable {
    case permissionDenied
    case networkUnavailable
    case sendFailed(Int32)
}

public enum UDPWakeOnLANBroadcaster {
    public static func send(
        packet: Data,
        toBroadcastAddresses targets: [String],
        port: UInt16 = WakeOnLANPacket.defaultPort
    ) throws(WakeOnLANBroadcastError) {
        guard packet.count == WakeOnLANPacket.byteCount, !targets.isEmpty else {
            throw .networkUnavailable
        }
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            throw classifyErrno(errno)
        }
        defer { Darwin.close(fd) }

        var enableBroadcast: Int32 = 1
        let optStatus = setsockopt(
            fd,
            SOL_SOCKET,
            SO_BROADCAST,
            &enableBroadcast,
            socklen_t(MemoryLayout<Int32>.size)
        )
        guard optStatus == 0 else {
            throw classifyErrno(errno)
        }

        var sentCount = 0
        var lastErrno: Int32 = 0
        var sawPermissionDenied = false
        var sawNetworkUnavailable = false

        for target in targets {
            switch sendBroadcastDatagram(fd: fd, packet: packet, target: target, port: port) {
            case .sent:
                sentCount += 1
            case .skipped:
                continue
            case let .failed(code):
                lastErrno = code
                if code == EPERM || code == EACCES {
                    sawPermissionDenied = true
                } else if code == ENETUNREACH || code == ENETDOWN || code == EHOSTUNREACH || code == EADDRNOTAVAIL {
                    sawNetworkUnavailable = true
                }
            }
        }

        if sentCount > 0 {
            return
        }
        if sawPermissionDenied {
            throw .permissionDenied
        }
        if sawNetworkUnavailable || lastErrno == 0 {
            throw .networkUnavailable
        }
        throw .sendFailed(lastErrno)
    }

    private enum DatagramSendResult {
        case sent
        case skipped
        case failed(Int32)
    }

    private static func sendBroadcastDatagram(
        fd: Int32,
        packet: Data,
        target: String,
        port: UInt16
    ) -> DatagramSendResult {
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = port.bigEndian
        guard inet_pton(AF_INET, target, &destination.sin_addr) == 1 else {
            return .skipped
        }
        let bytesSent = packet.withUnsafeBytes { rawBuffer -> ssize_t in
            guard let baseAddress = rawBuffer.baseAddress else {
                return -1
            }
            return withUnsafePointer(to: &destination) { destPtr in
                destPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                    Darwin.sendto(
                        fd,
                        baseAddress,
                        packet.count,
                        0,
                        sockAddrPtr,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }
        return bytesSent == packet.count ? .sent : .failed(errno)
    }

    private static func classifyErrno(_ code: Int32) -> WakeOnLANBroadcastError {
        if code == EPERM || code == EACCES {
            return .permissionDenied
        }
        if code == ENETUNREACH || code == ENETDOWN || code == EHOSTUNREACH || code == EADDRNOTAVAIL {
            return .networkUnavailable
        }
        return .sendFailed(code)
    }
}
