import CryptoKit
import Foundation
import NetworkAdapters

struct HostTailnetStateKeyStore: Sendable {
    static let defaultService = "uk.co.comonad.vetro.host.tailnet"
    static let defaultAccount = "node-state-key-v1"
    static let keyByteCount = 32

    private let backend: any KeychainRecordBackend
    private let service: String
    private let account: String

    init(
        backend: any KeychainRecordBackend = SystemKeychainRecordBackend(),
        service: String = HostTailnetStateKeyStore.defaultService,
        account: String = HostTailnetStateKeyStore.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    func loadOrCreateKey() throws(NetworkAdapterError) -> SymmetricKey {
        if let savedBytes = try backend.readData(service: service, account: account) {
            guard savedBytes.count == Self.keyByteCount else {
                throw .peerPersistenceFailed("The saved tailnet state key has the wrong length")
            }
            return SymmetricKey(data: savedBytes)
        }
        let freshKey = SymmetricKey(size: .bits256)
        try backend.writeData(freshKey.withUnsafeBytes { Data($0) }, service: service, account: account)
        return freshKey
    }
}
