import CoreProtocol
import Darwin
import Foundation

public struct LocalIPv4BroadcastInterface: Equatable, Sendable {
    public let interfaceName: String
    public let interfaceIndex: UInt32
    public let ipv4Address: String
    public let netmask: String
    public let isLoopback: Bool
    public let isUpAndRunning: Bool
    public let isBroadcastCapable: Bool
    public let isPointToPoint: Bool

    public init(
        interfaceName: String,
        interfaceIndex: UInt32,
        ipv4Address: String,
        netmask: String,
        isLoopback: Bool,
        isUpAndRunning: Bool,
        isBroadcastCapable: Bool = true,
        isPointToPoint: Bool = false
    ) {
        self.interfaceName = interfaceName
        self.interfaceIndex = interfaceIndex
        self.ipv4Address = ipv4Address
        self.netmask = netmask
        self.isLoopback = isLoopback
        self.isUpAndRunning = isUpAndRunning
        self.isBroadcastCapable = isBroadcastCapable
        self.isPointToPoint = isPointToPoint
    }
}

public struct WakeOnLANInterfaceTarget: Equatable, Sendable {
    public let interfaceIndex: UInt32
    public let broadcastAddresses: [String]

    public init(interfaceIndex: UInt32, broadcastAddresses: [String]) {
        self.interfaceIndex = interfaceIndex
        self.broadcastAddresses = broadcastAddresses
    }
}

public enum WakeOnLANBroadcastTargets {
    public static let limitedBroadcastAddress = "255.255.255.255"

    public static func computeBoundTargets(
        from interfaces: [LocalIPv4BroadcastInterface]
    ) -> [WakeOnLANInterfaceTarget] {
        var order: [UInt32] = []
        var addressesByIndex: [UInt32: [String]] = [:]
        var seenByIndex: [UInt32: Set<String>] = [:]

        for entry in interfaces {
            guard entry.interfaceIndex > 0,
                  isPhysicalLANInterfaceName(entry.interfaceName),
                  entry.isUpAndRunning,
                  !entry.isLoopback,
                  entry.isBroadcastCapable,
                  !entry.isPointToPoint,
                  let directed = directedBroadcastAddress(ip: entry.ipv4Address, netmask: entry.netmask)
            else {
                continue
            }
            if addressesByIndex[entry.interfaceIndex] == nil {
                order.append(entry.interfaceIndex)
                addressesByIndex[entry.interfaceIndex] = []
                seenByIndex[entry.interfaceIndex] = []
            }
            if seenByIndex[entry.interfaceIndex]?.insert(directed).inserted == true {
                addressesByIndex[entry.interfaceIndex]?.append(directed)
            }
        }

        return order.compactMap { index in
            guard var addresses = addressesByIndex[index], !addresses.isEmpty else {
                return nil
            }
            if seenByIndex[index]?.insert(limitedBroadcastAddress).inserted == true {
                addresses.append(limitedBroadcastAddress)
            }
            return WakeOnLANInterfaceTarget(interfaceIndex: index, broadcastAddresses: addresses)
        }
    }

    public static func isPhysicalLANInterfaceName(_ name: String) -> Bool {
        guard name.hasPrefix("en"), name.count > 2 else {
            return false
        }
        return name.dropFirst(2).allSatisfy(\.isASCII) && name.dropFirst(2).allSatisfy(\.isNumber)
    }

    public static func liveBoundTargets() -> [WakeOnLANInterfaceTarget] {
        computeBoundTargets(from: enumerateActiveIPv4Interfaces())
    }

    public static func hasActiveLocalIPv4Interface() -> Bool {
        !liveBoundTargets().isEmpty
    }

    private static func directedBroadcastAddress(ip: String, netmask: String) -> String? {
        guard let ipValue = parseIPv4HostOrder(ip),
              let minPrivateMask = privateBlockMinimumMask(for: ipValue),
              let maskValue = parseIPv4HostOrder(netmask),
              maskValue >= minPrivateMask,
              maskValue <= 0xFFFF_FFFC
        else {
            return nil
        }
        let inverted = ~maskValue
        guard (inverted & (inverted &+ 1)) == 0 else {
            return nil
        }
        let broadcast = (ipValue & maskValue) | inverted
        return formatIPv4HostOrder(broadcast)
    }

    private static func privateBlockMinimumMask(for ipValue: UInt32) -> UInt32? {
        if (ipValue & 0xFF00_0000) == 0x0A00_0000 {
            return 0xFF00_0000
        }
        if (ipValue & 0xFFF0_0000) == 0xAC10_0000 {
            return 0xFFF0_0000
        }
        if (ipValue & 0xFFFF_0000) == 0xC0A8_0000 {
            return 0xFFFF_0000
        }
        return nil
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
            let index = if_nametoindex(entry.ifa_name)
            results.append(
                LocalIPv4BroadcastInterface(
                    interfaceName: String(cString: entry.ifa_name),
                    interfaceIndex: index,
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

public enum WakeOnLANDatagramResult: Equatable, Sendable {
    case sent
    case skipped
    case failed(Int32)
}

public enum WakeOnLANSocketOpenResult: Equatable, Sendable {
    case opened(Int32)
    case failed(Int32)
}

public struct WakeOnLANSocketOperations: Sendable {
    public var createSocket: @Sendable (Int32, Int32, Int32) -> WakeOnLANSocketOpenResult
    public var setSocketOption: @Sendable (Int32, Int32, Int32, Data) -> Int32
    public var sendDatagram: @Sendable (Int32, Data, String, UInt16) -> WakeOnLANDatagramResult
    public var closeSocket: @Sendable (Int32) -> Void

    public init(
        createSocket: @escaping @Sendable (Int32, Int32, Int32) -> WakeOnLANSocketOpenResult,
        setSocketOption: @escaping @Sendable (Int32, Int32, Int32, Data) -> Int32,
        sendDatagram: @escaping @Sendable (Int32, Data, String, UInt16) -> WakeOnLANDatagramResult,
        closeSocket: @escaping @Sendable (Int32) -> Void
    ) {
        self.createSocket = createSocket
        self.setSocketOption = setSocketOption
        self.sendDatagram = sendDatagram
        self.closeSocket = closeSocket
    }

    public static let system = WakeOnLANSocketOperations(
        createSocket: { domain, type, proto in
            let fd = Darwin.socket(domain, type, proto)
            if fd >= 0 {
                return .opened(fd)
            }
            return .failed(errno != 0 ? errno : EIO)
        },
        setSocketOption: { fd, level, optionName, optionData in
            let status = optionData.withUnsafeBytes { rawBuffer -> Int32 in
                guard let baseAddress = rawBuffer.baseAddress else {
                    return -1
                }
                return Darwin.setsockopt(fd, level, optionName, baseAddress, socklen_t(rawBuffer.count))
            }
            return status == 0 ? 0 : (errno != 0 ? errno : EIO)
        },
        sendDatagram: { fd, packet, target, port in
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
            return bytesSent == packet.count ? .sent : .failed(errno != 0 ? errno : EIO)
        },
        closeSocket: { fd in
            _ = Darwin.close(fd)
        }
    )
}

public enum UDPWakeOnLANBroadcaster {
    public static func send(
        packet: Data,
        to targets: [WakeOnLANInterfaceTarget],
        port: UInt16 = WakeOnLANPacket.defaultPort,
        operations: WakeOnLANSocketOperations = .system
    ) throws(WakeOnLANBroadcastError) {
        guard packet.count == WakeOnLANPacket.byteCount, !targets.isEmpty else {
            throw .networkUnavailable
        }

        var summary = BroadcastSendSummary()
        for interfaceTarget in targets {
            guard interfaceTarget.interfaceIndex > 0, !interfaceTarget.broadcastAddresses.isEmpty else {
                continue
            }
            sendOnInterface(
                packet: packet,
                target: interfaceTarget,
                port: port,
                operations: operations,
                summary: &summary
            )
        }

        if summary.sentCount > 0 {
            return
        }
        if summary.sawPermissionDenied {
            throw .permissionDenied
        }
        if summary.sawNetworkUnavailable || summary.lastErrno == 0 {
            throw .networkUnavailable
        }
        throw .sendFailed(summary.lastErrno)
    }

    private struct BroadcastSendSummary {
        var sentCount = 0
        var lastErrno: Int32 = 0
        var sawPermissionDenied = false
        var sawNetworkUnavailable = false

        mutating func recordFailure(_ code: Int32) {
            lastErrno = code
            if code == EPERM || code == EACCES {
                sawPermissionDenied = true
            } else if code == ENETUNREACH
                || code == ENETDOWN
                || code == EHOSTUNREACH
                || code == EADDRNOTAVAIL
                || code == ENXIO {
                sawNetworkUnavailable = true
            }
        }
    }

    private static func sendOnInterface(
        packet: Data,
        target: WakeOnLANInterfaceTarget,
        port: UInt16,
        operations: WakeOnLANSocketOperations,
        summary: inout BroadcastSendSummary
    ) {
        let fd: Int32
        switch operations.createSocket(AF_INET, SOCK_DGRAM, IPPROTO_UDP) {
        case let .opened(descriptor):
            fd = descriptor
        case let .failed(code):
            summary.recordFailure(code)
            return
        }
        defer { operations.closeSocket(fd) }

        let broadcastOption = optionBytes(Int32(1))
        let broadcastStatus = operations.setSocketOption(fd, SOL_SOCKET, SO_BROADCAST, broadcastOption)
        guard broadcastStatus == 0 else {
            summary.recordFailure(broadcastStatus)
            return
        }

        let ttlOption = optionBytes(Int32(1))
        let ttlStatus = operations.setSocketOption(fd, IPPROTO_IP, IP_TTL, ttlOption)
        guard ttlStatus == 0 else {
            summary.recordFailure(ttlStatus)
            return
        }

        let boundInterfaceOption = optionBytes(target.interfaceIndex)
        let bindStatus = operations.setSocketOption(fd, IPPROTO_IP, IP_BOUND_IF, boundInterfaceOption)
        guard bindStatus == 0 else {
            summary.recordFailure(bindStatus)
            return
        }

        for address in target.broadcastAddresses {
            switch operations.sendDatagram(fd, packet, address, port) {
            case .sent:
                summary.sentCount += 1
            case .skipped:
                continue
            case let .failed(code):
                summary.recordFailure(code)
            }
        }
    }

    private static func optionBytes(_ value: some FixedWidthInteger) -> Data {
        withUnsafeBytes(of: value) { Data($0) }
    }
}
