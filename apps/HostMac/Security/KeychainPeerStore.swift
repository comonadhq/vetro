import CryptoNoise
import Foundation
import NetworkAdapters
import Security

protocol KeychainRecordBackend: Sendable {
    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data?
    func writeData(_ data: Data, service: String, account: String) throws(NetworkAdapterError)
    func deleteData(service: String, account: String) throws(NetworkAdapterError)
}

struct SystemKeychainRecordBackend: KeychainRecordBackend {
    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw .peerPersistenceFailed("Keychain read failed with status \(status)")
        }
        return data
    }

    func writeData(_ data: Data, service: String, account: String) throws(NetworkAdapterError) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw .peerPersistenceFailed("Keychain update failed with status \(updateStatus)")
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw .peerPersistenceFailed("Keychain add failed with status \(addStatus)")
        }
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw .peerPersistenceFailed("Keychain delete failed with status \(status)")
        }
    }
}

actor KeychainPeerStore: PeerStore {
    static let defaultService = "com.comonadhq.vetro.host.peers"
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
