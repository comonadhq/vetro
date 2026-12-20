import CoreProtocol
import Darwin
import Foundation
import NetworkAdapters

struct InterfaceAddress: Equatable, Sendable {
    let interfaceName: String
    let ipv4Address: String
    let isLoopback: Bool
}

struct InterfaceLinkAddress: Equatable, Sendable {
    let interfaceName: String
    let macAddress: MACAddress
    let isEthernet: Bool
    let isLoopback: Bool
    let isUpAndRunning: Bool
}

enum HostNetworkAddressResolver {
    static func preferredLANIPv4Address() -> String? {
        selectPreferredIPv4(from: enumerateActiveIPv4Interfaces())
    }

    static func preferredWakeMACAddresses() -> [MACAddress] {
        selectWakeMACAddresses(
            ipv4Candidates: enumerateActiveIPv4Interfaces(),
            linkCandidates: enumerateLinkInterfaces()
        )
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

    static func selectWakeMACAddresses(
        ipv4Candidates: [InterfaceAddress],
        linkCandidates: [InterfaceLinkAddress]
    ) -> [MACAddress] {
        var bestIPv4RankByInterface: [String: Int] = [:]
        for candidate in ipv4Candidates {
            guard !candidate.isLoopback,
                  !candidate.ipv4Address.hasPrefix("127."),
                  !TailscaleAddressClassifier.isTailscaleIPv4Address(candidate.ipv4Address)
            else {
                continue
            }
            let rank = priorityRank(for: candidate)
            if let existing = bestIPv4RankByInterface[candidate.interfaceName] {
                if rank < existing {
                    bestIPv4RankByInterface[candidate.interfaceName] = rank
                }
            } else {
                bestIPv4RankByInterface[candidate.interfaceName] = rank
            }
        }

        let eligibleLinks = linkCandidates.filter { candidate in
            candidate.isEthernet
                && !candidate.isLoopback
                && candidate.isUpAndRunning
                && isPhysicalLANInterfaceName(candidate.interfaceName)
        }
        let rankedLinks = eligibleLinks.sorted { lhs, rhs in
            let leftRank = bestIPv4RankByInterface[lhs.interfaceName] ?? 5
            let rightRank = bestIPv4RankByInterface[rhs.interfaceName] ?? 5
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            return lhs.interfaceName < rhs.interfaceName
        }

        var unique: [MACAddress] = []
        var seen: Set<MACAddress> = []
        for link in rankedLinks {
            guard seen.insert(link.macAddress).inserted else {
                continue
            }
            unique.append(link.macAddress)
            if unique.count == HostWakeInfo.maxMACAddresses {
                break
            }
        }
        return unique
    }

    private static func isPhysicalLANInterfaceName(_ name: String) -> Bool {
        guard name.hasPrefix("en"), name.count > 2 else {
            return false
        }
        return name.dropFirst(2).allSatisfy(\.isASCII) && name.dropFirst(2).allSatisfy(\.isNumber)
    }

    private static func priorityRank(for candidate: InterfaceAddress) -> Int {
        let isEthernetOrWiFi = isPhysicalLANInterfaceName(candidate.interfaceName)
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

    private static func enumerateLinkInterfaces() -> [InterfaceLinkAddress] {
        var interfaceList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaceList) == 0, let first = interfaceList else {
            return []
        }
        defer { freeifaddrs(interfaceList) }

        guard let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) else {
            return []
        }

        var results: [InterfaceLinkAddress] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let entry = current.pointee
            cursor = entry.ifa_next
            guard let addr = entry.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK)
            else {
                continue
            }
            let flags = Int32(entry.ifa_flags)
            let parsed: (mac: MACAddress, isEthernet: Bool)? = addr.withMemoryRebound(
                to: sockaddr_dl.self,
                capacity: 1
            ) { sdlPtr in
                let sdlLen = Int(sdlPtr.pointee.sdl_len)
                let nameLen = Int(sdlPtr.pointee.sdl_nlen)
                let addrLen = Int(sdlPtr.pointee.sdl_alen)
                guard addrLen == MACAddress.byteCount,
                      dataOffset + nameLen + addrLen <= sdlLen
                else {
                    return nil
                }
                let rawStart = UnsafeRawPointer(sdlPtr).advanced(by: dataOffset + nameLen)
                let rawData = Data(bytes: rawStart, count: addrLen)
                guard let mac = try? MACAddress(bytes: rawData) else {
                    return nil
                }
                return (mac, sdlPtr.pointee.sdl_type == UInt8(IFT_ETHER))
            }
            guard let parsed else {
                continue
            }
            let name = String(cString: entry.ifa_name)
            results.append(
                InterfaceLinkAddress(
                    interfaceName: name,
                    macAddress: parsed.mac,
                    isEthernet: parsed.isEthernet,
                    isLoopback: (flags & IFF_LOOPBACK) != 0,
                    isUpAndRunning: (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
                )
            )
        }
        return results
    }
}
