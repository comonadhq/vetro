import CryptoNoise
import Foundation
import TransportCore

/// `tailnetNodeID` is the stable node ID that the last tailnet Session of the Client proved with whois.
/// It is `nil` until the Client joins over the tailnet, and a record saved without it decodes as `nil`.
public struct PairedPeer: Equatable, Hashable, Sendable, Codable {
    public let id: String
    public let name: String
    public let publicKeyHex: String
    public let pairedAtUnixSeconds: Int64
    public internal(set) var tailnetNodeID: TailnetStableNodeID?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case publicKeyHex
        case pairedAtUnixSeconds
        case tailnetNodeID
    }

    public init(
        id: String,
        name: String,
        publicKey: NoisePublicKey,
        pairedAtUnixSeconds: Int64,
        tailnetNodeID: TailnetStableNodeID? = nil
    ) {
        self.id = id
        self.name = name
        publicKeyHex = publicKey.hexString
        self.pairedAtUnixSeconds = pairedAtUnixSeconds
        self.tailnetNodeID = tailnetNodeID
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        publicKeyHex = try container.decode(String.self, forKey: .publicKeyHex)
        pairedAtUnixSeconds = try container.decode(Int64.self, forKey: .pairedAtUnixSeconds)
        guard let rawNodeID = try container.decodeIfPresent(String.self, forKey: .tailnetNodeID) else {
            tailnetNodeID = nil
            return
        }
        do {
            tailnetNodeID = try TailnetStableNodeID(validating: rawNodeID)
        } catch {
            throw DecodingError.dataCorruptedError(
                forKey: .tailnetNodeID,
                in: container,
                debugDescription: "\(error)"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(publicKeyHex, forKey: .publicKeyHex)
        try container.encode(pairedAtUnixSeconds, forKey: .pairedAtUnixSeconds)
        try container.encodeIfPresent(tailnetNodeID?.rawValue, forKey: .tailnetNodeID)
    }

    public func noisePublicKey() throws(NoiseError) -> NoisePublicKey {
        try NoisePublicKey(hexString: publicKeyHex)
    }

    public var withoutTailnetNodeID: PairedPeer {
        var unlinked = self
        unlinked.tailnetNodeID = nil
        return unlinked
    }
}

public protocol PeerStore: Sendable {
    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer]
    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError)
    /// Sets the node ID of the saved Pairing with `publicKey`, with no suspension between its read and its write.
    /// It writes nothing when that Pairing is gone, so it never writes a revoked Client back.
    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError)
    /// Clears the node ID of each saved Pairing. Each Pairing and its key stay.
    func clearTailnetNodeIDs() async throws(NetworkAdapterError)
    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError)
    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool
}

public actor InMemoryPeerStore: PeerStore {
    private var peersByKeyHex: [String: PairedPeer] = [:]
    private var injectedSaveError: NetworkAdapterError?

    public init(initialPeers: [PairedPeer] = []) {
        for peer in initialPeers {
            peersByKeyHex[peer.publicKeyHex] = peer
        }
    }

    public func setInjectedSaveError(_ error: NetworkAdapterError?) {
        injectedSaveError = error
    }

    public func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        peersByKeyHex.values.sorted { $0.pairedAtUnixSeconds < $1.pairedAtUnixSeconds }
    }

    public func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        if let injectedSaveError {
            throw injectedSaveError
        }
        peersByKeyHex[peer.publicKeyHex] = peer
    }

    public func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        peersByKeyHex[publicKey.hexString]?.tailnetNodeID = nodeID
    }

    public func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        peersByKeyHex = peersByKeyHex.mapValues(\.withoutTailnetNodeID)
    }

    public func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        peersByKeyHex.removeValue(forKey: publicKey.hexString)
    }

    public func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        var matched = false
        for storedHex in peersByKeyHex.keys {
            if let candidate = try? NoisePublicKey(hexString: storedHex), candidate == publicKey {
                matched = true
            }
        }
        return matched
    }
}
