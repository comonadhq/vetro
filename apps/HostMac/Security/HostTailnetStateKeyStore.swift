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
        return try replaceKey()
    }

    func replaceKey() throws(NetworkAdapterError) -> SymmetricKey {
        let freshKey = SymmetricKey(size: .bits256)
        try backend.writeData(freshKey.withUnsafeBytes { Data($0) }, service: service, account: account)
        return freshKey
    }

    static func stateDirectory(in supportDirectory: URL, bundleIdentifier: String) throws -> URL {
        var directory = supportDirectory
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("tailnet", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: directory.path(percentEncoded: false)
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }
}
