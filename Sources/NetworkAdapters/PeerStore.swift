import CryptoNoise
import Foundation

public struct PairedPeer: Equatable, Hashable, Sendable, Codable {
    public let id: String
    public let name: String
    public let publicKeyHex: String
    public let pairedAtUnixSeconds: Int64

    public init(id: String, name: String, publicKey: NoisePublicKey, pairedAtUnixSeconds: Int64) {
        self.id = id
        self.name = name
        publicKeyHex = publicKey.hexString
        self.pairedAtUnixSeconds = pairedAtUnixSeconds
    }

    public func noisePublicKey() throws(NoiseError) -> NoisePublicKey {
        try NoisePublicKey(hexString: publicKeyHex)
    }
}

public protocol PeerStore: Sendable {
    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer]
    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError)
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
