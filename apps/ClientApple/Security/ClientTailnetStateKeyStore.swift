import CryptoKit
import Foundation

struct ClientTailnetStateKeyStore: Sendable {
    static let defaultService = "uk.co.comonad.vetro.client.tailnet"
    static let defaultAccount = "node-state-key-v1"
    static let keyByteCount = 32

    private let backend: any ClientKeychainBackend

    init(backend: any ClientKeychainBackend = SystemClientKeychainBackend()) {
        self.backend = backend
    }

    func loadOrCreateKey() throws(ClientKeychainError) -> SymmetricKey {
        if let saved = try backend.readData(service: Self.defaultService, account: Self.defaultAccount) {
            guard saved.count == Self.keyByteCount else {
                throw .decodingFailed("The tailnet node state key has \(saved.count) bytes")
            }
            return SymmetricKey(data: saved)
        }
        return try replaceKey()
    }

    func replaceKey() throws(ClientKeychainError) -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        try backend.writeData(raw, service: Self.defaultService, account: Self.defaultAccount)
        return key
    }

    static func stateDirectory(fileManager: FileManager = .default) throws -> URL {
        var directory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("TailnetNode", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }
}
