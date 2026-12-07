import CryptoNoise
import Foundation
import NetworkAdapters

actor HostRevokeMarks: RevokeMarkStore {
    static let defaultService = "uk.co.comonad.vetro.host.revoke-marks"
    static let defaultAccount = "pending-revokes-v1"

    private let backend: any KeychainRecordBackend
    private let service: String
    private let account: String

    init(
        backend: any KeychainRecordBackend = SystemKeychainRecordBackend(),
        service: String = HostRevokeMarks.defaultService,
        account: String = HostRevokeMarks.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    func loadMarks() async throws(NetworkAdapterError) -> [NoisePublicKey] {
        let hexes = try readMarkHexes()
        var keys: [NoisePublicKey] = []
        keys.reserveCapacity(hexes.count)
        for hex in hexes.sorted() {
            do {
                try keys.append(NoisePublicKey(hexString: hex))
            } catch {
                throw .peerPersistenceFailed("Failed to decode revoke mark key")
            }
        }
        return keys
    }

    func saveMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        var hexes = try readMarkHexes()
        if hexes.insert(publicKey.hexString).inserted {
            try writeMarkHexes(hexes)
        }
    }

    func clearMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        var hexes = try readMarkHexes()
        guard hexes.remove(publicKey.hexString) != nil else {
            return
        }
        try writeMarkHexes(hexes)
    }

    private func readMarkHexes() throws(NetworkAdapterError) -> Set<String> {
        guard let rawData = try backend.readData(service: service, account: account) else {
            return []
        }
        do {
            return try Set(JSONDecoder().decode([String].self, from: rawData))
        } catch {
            throw .peerPersistenceFailed("Failed to decode revoke marks")
        }
    }

    private func writeMarkHexes(_ hexes: Set<String>) throws(NetworkAdapterError) {
        if hexes.isEmpty {
            try backend.deleteData(service: service, account: account)
            return
        }
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(hexes.sorted())
        } catch {
            throw .peerPersistenceFailed("Failed to encode revoke marks")
        }
        try backend.writeData(encoded, service: service, account: account)
    }
}
