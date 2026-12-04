import Foundation

/// One status read of a library node. `backendState` is the Tailscale backend state name, such as `Running`.
public struct TailnetLibraryStatus: Decodable, Equatable, Sendable {
    public let backendState: String
    public let signInURL: URL?
    public let selfNode: TailnetLibrarySelf?
    public let homeRelayRegion: String?
    public let peers: [TailnetLibraryPeer]

    private enum CodingKeys: String, CodingKey {
        case backendState
        case signInURL
        case selfNode = "self"
        case homeRelayRegion
        case peers
    }
}

public struct TailnetLibrarySelf: Decodable, Equatable, Sendable {
    public let stableNodeID: String
    public let nodeName: String
    public let loginName: String
    public let tailnetName: String
    public let magicDNSSuffix: String
    public let addresses: [String]
    public let keyExpiry: Date?
}

public struct TailnetLibraryPeer: Decodable, Equatable, Sendable {
    public let stableNodeID: String
    public let hostName: String
    public let dnsName: String
    public let isOnline: Bool
    public let currentAddress: String?
    public let peerRelayAddress: String?
    public let isActive: Bool
    public let lastPing: TailnetLibraryPing?

    private enum CodingKeys: String, CodingKey {
        case stableNodeID
        case hostName
        case dnsName
        case isOnline = "online"
        case currentAddress
        case peerRelayAddress
        case isActive = "active"
        case lastPing
    }
}

public enum TailnetLibraryPing: Decodable, Equatable, Sendable {
    case reply(latencySeconds: Double)
    case timedOut

    private enum CodingKeys: String, CodingKey {
        case kind
        case latencySeconds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        switch kind {
        case "reply":
            self = try .reply(latencySeconds: container.decodeIfPresent(Double.self, forKey: .latencySeconds) ?? 0)
        case "timedOut":
            self = .timedOut
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: container,
                debugDescription: "unknown ping kind \(kind)"
            )
        }
    }
}

/// The whois reply, in the field names of the Tailscale LocalAPI whois response.
public struct TailnetLibraryWhois: Decodable, Equatable, Sendable {
    public let stableNodeID: String
    public let loginName: String
    public let tags: [String]
    public let isOnline: Bool?
    public let isExpired: Bool

    private enum CodingKeys: String, CodingKey {
        case node = "Node"
        case userProfile = "UserProfile"
    }

    private enum NodeKeys: String, CodingKey {
        case stableID = "StableID"
        case tags = "Tags"
        case online = "Online"
        case expired = "Expired"
    }

    private enum UserProfileKeys: String, CodingKey {
        case loginName = "LoginName"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let node = try container.nestedContainer(keyedBy: NodeKeys.self, forKey: .node)
        let userProfile = try container.nestedContainer(keyedBy: UserProfileKeys.self, forKey: .userProfile)
        stableNodeID = try node.decode(String.self, forKey: .stableID)
        tags = try node.decodeIfPresent([String].self, forKey: .tags) ?? []
        isOnline = try node.decodeIfPresent(Bool.self, forKey: .online)
        isExpired = try node.decode(Bool.self, forKey: .expired)
        loginName = try userProfile.decode(String.self, forKey: .loginName)
    }
}
