import Darwin
import Foundation
import Network
import NetworkAdapters

struct InterfaceIPv6Address: Equatable, Sendable {
    struct Flags: OptionSet {
        let rawValue: Int32

        static let unusable = Self(
            rawValue: IN6_IFF_TENTATIVE | IN6_IFF_DUPLICATED | IN6_IFF_DETACHED | IN6_IFF_DEPRECATED | IN6_IFF_CLAT46
        )
        static let temporary = Self(rawValue: IN6_IFF_TEMPORARY)
    }

    let interfaceName: String
    let address: IPv6Address
    var flags: Flags = []
}

extension HostNetworkAddressResolver {
    static func preferredLANAddress() -> String? {
        selectPreferredAddress(ipv4: enumerateActiveIPv4Interfaces(), ipv6: enumerateActiveIPv6Interfaces())
    }

    static func selectPreferredAddress(ipv4: [InterfaceAddress], ipv6: [InterfaceIPv6Address]) -> String? {
        let known = ipv4.filter { !isForTranslationOnly($0.ipv4Address) }
        let real = known.filter { candidate in
            WakeOnLANBroadcastTargets.isPhysicalLANInterfaceName(candidate.interfaceName)
                && !isLinkLocalAddress(candidate.ipv4Address)
        }
        let routable = ipv6.filter { candidate in
            WakeOnLANBroadcastTargets.isPhysicalLANInterfaceName(candidate.interfaceName)
                && candidate.flags.isDisjoint(with: .unusable)
                && isRoutable(candidate.address)
        }
        return selectPreferredIPv4(from: real)
            ?? routable.min { rank(of: $0) < rank(of: $1) }.map { "\($0.address)" }
            ?? selectPreferredIPv4(from: known)
    }

    static func isForAPhone(_ host: String) -> Bool {
        let bare = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return isPrivateLANAddress(host) || IPv6Address(bare).map { isRoutable($0) && $0.isUniqueLocal } == true
    }

    private static func isForTranslationOnly(_ address: String) -> Bool {
        let octets = address.split(separator: ".").compactMap { UInt8($0) }
        return octets.count == 4 && octets.starts(with: [192, 0, 0]) && octets[3] < 8
    }

    private static func isRoutable(_ address: IPv6Address) -> Bool {
        !address.isAny && !address.isLoopback && !address.isLinkLocal && !address.isMulticast
            && address.asIPv4 == nil
            && !TailscaleAddressClassifier.isTailscaleIPAddress("\(address)")
    }

    private static func rank(of candidate: InterfaceIPv6Address) -> (Int, String) {
        (
            (candidate.address.isUniqueLocal ? 0 : 2) + (candidate.flags.contains(.temporary) ? 1 : 0),
            "\(candidate.interfaceName) \(candidate.address)"
        )
    }

    private static func enumerateActiveIPv6Interfaces() -> [InterfaceIPv6Address] {
        var interfaceList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaceList) == 0, let first = interfaceList else {
            return []
        }
        defer { freeifaddrs(interfaceList) }
        let probe = socket(AF_INET6, SOCK_DGRAM, 0)
        defer { close(probe) }
        return sequence(first: first, next: \.pointee.ifa_next).compactMap { current in
            let entry = current.pointee
            let isRunning = Int32(entry.ifa_flags) & (IFF_UP | IFF_RUNNING) == IFF_UP | IFF_RUNNING
            guard isRunning, let socketAddress = entry.ifa_addr,
                  socketAddress.pointee.sa_family == UInt8(AF_INET6)
            else {
                return nil
            }
            let place = socketAddress.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
            let name = String(cString: entry.ifa_name)
            return IPv6Address(withUnsafeBytes(of: place.sin6_addr) { Data($0) }).map {
                InterfaceIPv6Address(interfaceName: name, address: $0, flags: flags(of: place, on: name, probe: probe))
            }
        }
    }

    private static func flags(of place: sockaddr_in6, on name: String, probe: Int32) -> InterfaceIPv6Address.Flags {
        var request = in6_ifreq()
        withUnsafeMutableBytes(of: &request.ifr_name) { $0.copyBytes(from: name.utf8.prefix($0.count - 1)) }
        request.ifr_ifru.ifru_addr = place
        let readsAndWrites: UInt = 0xC000_0000
        let getFlags = readsAndWrites | UInt(MemoryLayout<in6_ifreq>.size) << 16 | UInt(UInt8(ascii: "i")) << 8 | 73
        guard ioctl(probe, getFlags, &request) == 0 else {
            return []
        }
        return InterfaceIPv6Address.Flags(rawValue: request.ifr_ifru.ifru_flags6)
    }
}
