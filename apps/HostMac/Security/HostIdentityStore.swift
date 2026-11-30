import CryptoNoise
import Foundation
import NetworkAdapters

struct HostIdentityStore: Sendable {
    static let defaultService = "uk.co.comonad.vetro.host.identity"
    static let defaultAccount = "static-x25519-v1"

    private let backend: any KeychainRecordBackend
    private let service: String
    private let account: String

    init(
        backend: any KeychainRecordBackend = SystemKeychainRecordBackend(),
        service: String = HostIdentityStore.defaultService,
        account: String = HostIdentityStore.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    func loadOrCreateStaticKey() throws(NetworkAdapterError) -> NoisePrivateKey {
        if let existingBytes = try backend.readData(service: service, account: account) {
            do {
                return try NoisePrivateKey(rawBytes: existingBytes)
            } catch {
                throw .peerPersistenceFailed("Failed to decode persisted host static key")
            }
        }
        let freshKey = NoisePrivateKey()
        try backend.writeData(freshKey.rawRepresentation, service: service, account: account)
        return freshKey
    }
}
