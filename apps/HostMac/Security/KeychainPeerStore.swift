import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

protocol KeychainRecordBackend: Sendable {
    func hasData(service: String, account: String) throws(NetworkAdapterError) -> Bool
    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data?
    func readSecretData(service: String, account: String) throws(NetworkAdapterError) -> Data?
    func writeData(
        _ data: Data,
        service: String,
        account: String,
        accessibleAfterFirstUnlock: Bool
    ) throws(NetworkAdapterError)
    func deleteData(service: String, account: String) throws(NetworkAdapterError)
}

extension KeychainRecordBackend {
    func hasData(service: String, account: String) throws(NetworkAdapterError) -> Bool {
        try readData(service: service, account: account) != nil
    }

    func readSecretData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        try readData(service: service, account: account)
    }

    func writeData(_ data: Data, service: String, account: String) throws(NetworkAdapterError) {
        try writeData(data, service: service, account: account, accessibleAfterFirstUnlock: false)
    }
}

actor KeychainPeerStore: PeerStore {
    static let defaultService = "uk.co.comonad.vetro.host.peers"
    static let defaultAccount = "paired-clients-v1"

    private let backend: any KeychainRecordBackend
    private let service: String
    private let account: String

    init(
        backend: any KeychainRecordBackend = SystemKeychainRecordBackend(),
        service: String = KeychainPeerStore.defaultService,
        account: String = KeychainPeerStore.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    nonisolated func makeDefaultRevokeMarkStore() -> HostRevokeMarks {
        HostRevokeMarks(backend: backend)
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        guard let rawData = try backend.readData(service: service, account: account) else {
            return []
        }
        do {
            return try JSONDecoder().decode([PairedPeer].self, from: rawData)
        } catch {
            throw .peerPersistenceFailed("Failed to decode paired peers")
        }
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        var peers = try await loadPeers()
        peers.removeAll { $0.publicKeyHex == peer.publicKeyHex }
        peers.append(peer)
        try writePeers(peers)
    }

    func persistPeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        try await savePeer(peer)
    }

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        var peers = try await loadPeers()
        guard let index = peers.firstIndex(where: { $0.publicKeyHex == publicKey.hexString }),
              peers[index].tailnetNodeID != nodeID
        else {
            return
        }
        let saved = peers[index]
        peers[index] = PairedPeer(
            id: saved.id,
            name: saved.name,
            publicKey: publicKey,
            pairedAtUnixSeconds: saved.pairedAtUnixSeconds,
            tailnetNodeID: nodeID
        )
        try writePeers(peers)
    }

    func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        let peers = try await loadPeers()
        guard peers.contains(where: { $0.tailnetNodeID != nil }) else {
            return
        }
        try writePeers(peers.map(\.withoutTailnetNodeID))
    }

    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        var peers = try await loadPeers()
        let beforeCount = peers.count
        peers.removeAll { candidate in
            guard let key = try? candidate.noisePublicKey() else {
                return false
            }
            return key == publicKey
        }
        guard peers.count != beforeCount else {
            return
        }
        if peers.isEmpty {
            try backend.deleteData(service: service, account: account)
        } else {
            try writePeers(peers)
        }
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        let peers = try await loadPeers()
        var matched = false
        for peer in peers {
            if let key = try? peer.noisePublicKey(), key == publicKey {
                matched = true
            }
        }
        return matched
    }

    private func writePeers(_ peers: [PairedPeer]) throws(NetworkAdapterError) {
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(peers)
        } catch {
            throw .peerPersistenceFailed("Failed to encode paired peers")
        }
        try backend.writeData(encoded, service: service, account: account)
    }
}
