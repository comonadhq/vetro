import CryptoNoise
import Foundation
import NetworkAdapters

struct HostIdentityStore: Sendable {
    static let defaultService = "uk.co.comonad.vetro.host.identity"
    static let defaultAccount = "static-x25519-v1"
    static let keyIsMissing = NetworkAdapterError.peerPersistenceFailed(
        "The Host made a key before, and the Keychain does not have it"
    )

    private let backend: any KeychainRecordBackend
    private let service: String
    private let account: String
    private let mark: HostKeyMark

    init(
        backend: any KeychainRecordBackend = SystemKeychainRecordBackend(),
        service: String = HostIdentityStore.defaultService,
        account: String = HostIdentityStore.defaultAccount,
        mark: HostKeyMark = .inMemory()
    ) {
        self.backend = backend
        self.service = service
        self.account = account
        self.mark = mark
    }

    func remembering(with mark: HostKeyMark) -> Self {
        Self(backend: backend, service: service, account: account, mark: mark)
    }

    func hasKey() -> Bool {
        (try? backend.hasData(service: service, account: account)) ?? false
    }

    func forgetMissingKey() {
        mark.remove()
    }

    func loadOrCreateStaticKey() throws(NetworkAdapterError) -> NoisePrivateKey {
        if let existingBytes = try backend.readData(service: service, account: account) {
            guard let existingKey = try? NoisePrivateKey(rawBytes: existingBytes) else {
                throw .peerPersistenceFailed("Failed to decode persisted host static key")
            }
            mark.set()
            return existingKey
        }
        guard !mark.isSet else {
            throw Self.keyIsMissing
        }
        let freshKey = NoisePrivateKey()
        try backend.writeData(freshKey.rawRepresentation, service: service, account: account)
        mark.set()
        return freshKey
    }
}
