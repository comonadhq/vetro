import Darwin
import Foundation
import NetworkAdapters

struct InterfaceAddress: Equatable, Sendable {
    let interfaceName: String
    let ipv4Address: String
    let isLoopback: Bool
}

enum HostNetworkAddressResolver {
    static func preferredLANIPv4Address() -> String? {
        selectPreferredIPv4(from: enumerateActiveIPv4Interfaces())
    }

    static func selectPreferredIPv4(from candidates: [InterfaceAddress]) -> String? {
        let nonLoopback = candidates.filter {
            !$0.isLoopback
                && !$0.ipv4Address.hasPrefix("127.")
                && !TailscaleAddressClassifier.isTailscaleIPv4Address($0.ipv4Address)
        }
        guard !nonLoopback.isEmpty else {
            return nil
        }
        let ranked = nonLoopback.sorted { lhs, rhs in
            let leftRank = priorityRank(for: lhs)
            let rightRank = priorityRank(for: rhs)
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            return lhs.interfaceName < rhs.interfaceName
        }
        return ranked.first?.ipv4Address
    }

    private static func priorityRank(for candidate: InterfaceAddress) -> Int {
        let isEthernetOrWiFi = candidate.interfaceName.hasPrefix("en")
        let isPrivate = isPrivateLANAddress(candidate.ipv4Address)
        let isLinkLocal = candidate.ipv4Address.hasPrefix("169.254.")
        if isEthernetOrWiFi, isPrivate {
            return 0
        }
        if isPrivate {
            return 1
        }
        if isEthernetOrWiFi, !isLinkLocal {
            return 2
        }
        if !isLinkLocal {
            return 3
        }
        return 4
    }

    private static func isPrivateLANAddress(_ address: String) -> Bool {
        let octets = address.split(separator: ".").compactMap { UInt8($0) }
        guard octets.count == 4 else {
            return false
        }
        if octets[0] == 10 {
            return true
        }
        if octets[0] == 172, (16 ... 31).contains(octets[1]) {
            return true
        }
        return octets[0] == 192 && octets[1] == 168
    }

    private static func enumerateActiveIPv4Interfaces() -> [InterfaceAddress] {
        var interfaceList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaceList) == 0, let first = interfaceList else {
            return []
        }
        defer { freeifaddrs(interfaceList) }

        var results: [InterfaceAddress] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let entry = current.pointee
            cursor = entry.ifa_next
            let flags = Int32(entry.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  let addr = entry.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET)
            else {
                continue
            }
            var ipBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let ipv4String: String? = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sinPtr in
                var sinAddr = sinPtr.pointee.sin_addr
                guard inet_ntop(AF_INET, &sinAddr, &ipBuffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                    return nil
                }
                let bytes = ipBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                return String(bytes: bytes, encoding: .utf8)
            }
            guard let ipv4String, !ipv4String.isEmpty else {
                continue
            }
            let name = String(cString: entry.ifa_name)
            results.append(
                InterfaceAddress(
                    interfaceName: name,
                    ipv4Address: ipv4String,
                    isLoopback: (flags & IFF_LOOPBACK) != 0
                )
            )
        }
        return results
    }
}
