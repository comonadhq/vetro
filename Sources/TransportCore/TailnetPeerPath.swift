public enum TailnetPeerPath: Equatable, Sendable {
    case direct
    case peerRelay
    case relay
    case idle
    case offline
}

/// The fields of one Tailscale peer status that decide its path.
/// The peer `Relay` field is not here, because each peer always has a home relay region.
public struct TailnetPeerPathInput: Equatable, Sendable {
    public let isOnline: Bool
    public let currentAddress: String?
    public let peerRelayAddress: String?
    public let isActive: Bool

    public init(isOnline: Bool, currentAddress: String?, peerRelayAddress: String?, isActive: Bool) {
        self.isOnline = isOnline
        self.currentAddress = currentAddress
        self.peerRelayAddress = peerRelayAddress
        self.isActive = isActive
    }
}

public func classifyPeerPath(_ input: TailnetPeerPathInput) -> TailnetPeerPath {
    guard input.isOnline else {
        return .offline
    }
    if input.currentAddress != nil {
        return .direct
    }
    if input.peerRelayAddress != nil {
        return .peerRelay
    }
    return input.isActive ? .relay : .idle
}
