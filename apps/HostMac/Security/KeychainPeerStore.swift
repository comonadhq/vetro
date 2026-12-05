import CryptoNoise
import Foundation
import NetworkAdapters
import Security
import TransportCore

protocol KeychainRecordBackend: Sendable {
    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data?
    func writeData(_ data: Data, service: String, account: String) throws(NetworkAdapterError)
    func deleteData(service: String, account: String) throws(NetworkAdapterError)
}

struct SystemKeychainRecordBackend: KeychainRecordBackend {
    private let useDataProtectionKeychain: Bool

    init(useDataProtectionKeychain: Bool = SystemKeychainRecordBackend.processSupportsDataProtectionKeychain()) {
        self.useDataProtectionKeychain = useDataProtectionKeychain
    }

    static func processSupportsDataProtectionKeychain() -> Bool {
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let code = selfCode else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticRef = staticCode else {
            return false
        }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticRef, flags, &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let entitlements = dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else {
            return false
        }
        let hasAppID = entitlements["com.apple.application-identifier"] != nil
        let hasAccessGroups = entitlements["keychain-access-groups"] != nil
        return hasAppID || hasAccessGroups
    }

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        try readData(service: service, account: account, useDataProtection: useDataProtectionKeychain)
    }

    func writeData(_ data: Data, service: String, account: String) throws(NetworkAdapterError) {
        try writeData(data, service: service, account: account, useDataProtection: useDataProtectionKeychain)
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        try deleteData(service: service, account: account, useDataProtection: useDataProtectionKeychain)
    }

    private func baseQuery(service: String, account: String, useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    private func readData(
        service: String,
        account: String,
        useDataProtection: Bool
    ) throws(NetworkAdapterError) -> Data? {
        var query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecMissingEntitlement, useDataProtection {
            return try readData(service: service, account: account, useDataProtection: false)
        }
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw .peerPersistenceFailed("Keychain read failed with status \(status)")
        }
        return data
    }

    private func writeData(
        _ data: Data,
        service: String,
        account: String,
        useDataProtection: Bool
    ) throws(NetworkAdapterError) {
        let query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecMissingEntitlement, useDataProtection {
            try writeData(data, service: service, account: account, useDataProtection: false)
            return
        }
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
        if addStatus == errSecMissingEntitlement, useDataProtection {
            try writeData(data, service: service, account: account, useDataProtection: false)
            return
        }
        guard addStatus == errSecSuccess else {
            throw .peerPersistenceFailed("Keychain add failed with status \(addStatus)")
        }
    }

    private func deleteData(
        service: String,
        account: String,
        useDataProtection: Bool
    ) throws(NetworkAdapterError) {
        let query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecMissingEntitlement, useDataProtection {
            try deleteData(service: service, account: account, useDataProtection: false)
            return
        }
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw .peerPersistenceFailed("Keychain delete failed with status \(status)")
        }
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
