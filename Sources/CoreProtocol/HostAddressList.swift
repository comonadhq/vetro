import Foundation

public struct HostAddressKinds: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let localNetwork = Self(rawValue: 1 << 0)
    public static let tailscale = Self(rawValue: 1 << 1)
    public static let tunnel = Self(rawValue: 1 << 2)
    public static let all: Self = [.localNetwork, .tailscale, .tunnel]
}

public struct HostTailscaleNode: Equatable, Hashable, Sendable {
    public static let maxStableNodeIDByteCount = 64
    public static let maxSignerLoginNameByteCount = 254

    public let stableNodeID: String
    public let signerLoginName: String

    public init(stableNodeID: String, signerLoginName: String) throws(ProtocolError) {
        guard (1 ... Self.maxStableNodeIDByteCount).contains(stableNodeID.utf8.count),
              (1 ... Self.maxSignerLoginNameByteCount).contains(signerLoginName.utf8.count)
        else {
            throw .valueOutOfRange("hostAddresses has a wrong Tailscale node")
        }
        self.stableNodeID = stableNodeID
        self.signerLoginName = signerLoginName
    }
}

/// The addresses of a Host at one moment.
/// `pausedKinds` names each kind that the owner uses and that has no address at this moment.
public struct HostAddressList: Equatable, Hashable, Sendable {
    public static let maxAddresses = 8
    public static let maxAddressByteCount = 256

    public let addresses: [String]
    public let pausedKinds: HostAddressKinds
    public let tailscaleNode: HostTailscaleNode?

    public init(
        addresses: [String],
        pausedKinds: HostAddressKinds,
        tailscaleNode: HostTailscaleNode?
    ) throws(ProtocolError) {
        guard addresses.count <= Self.maxAddresses, Set(addresses).count == addresses.count else {
            throw .valueOutOfRange("hostAddresses needs at most \(Self.maxAddresses) different addresses")
        }
        for address in addresses {
            guard (1 ... Self.maxAddressByteCount).contains(address.utf8.count) else {
                throw .valueOutOfRange("hostAddresses has an address of a wrong length")
            }
        }
        guard HostAddressKinds.all.contains(pausedKinds) else {
            throw .valueOutOfRange("hostAddresses has an unknown kind")
        }
        self.addresses = addresses
        self.pausedKinds = pausedKinds
        self.tailscaleNode = tailscaleNode
    }
}
