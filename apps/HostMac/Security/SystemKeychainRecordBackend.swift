import Foundation
import NetworkAdapters
import Security

struct SecurityKeychainOperations: Sendable {
    static let statusSuccess: OSStatus = errSecSuccess
    static let statusItemNotFound: OSStatus = errSecItemNotFound

    var copyMatching: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    var update: @Sendable (CFDictionary, CFDictionary) -> OSStatus
    var add: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    var delete: @Sendable (CFDictionary) -> OSStatus

    fileprivate static let system = SecurityKeychainOperations(
        copyMatching: { SecItemCopyMatching($0, $1) },
        update: { SecItemUpdate($0, $1) },
        add: { SecItemAdd($0, $1) },
        delete: { SecItemDelete($0) }
    )
}

private enum KeychainPartition: CaseIterable {
    case login
    case dataProtection

    func query(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: self == .dataProtection
        ]
    }

    func isAbsent(_ status: OSStatus) -> Bool {
        status == errSecItemNotFound || (self == .dataProtection && status == errSecMissingEntitlement)
    }
}

struct SystemKeychainRecordBackend: KeychainRecordBackend {
    static let allowUnderTestsEnvironmentKey = "VETRO_RUN_SYSTEM_KEYCHAIN_TESTS"
    static let blockedUnderTestsReason =
        "System Keychain access is blocked under tests unless VETRO_RUN_SYSTEM_KEYCHAIN_TESTS=1"
    static let savedByANewerVersion = NetworkAdapterError.peerPersistenceFailed(
        "A newer version moved the record to the Data Protection Keychain"
    )
    static let movedRecordLabel = Data("moved".utf8)

    private struct LoginRecord {
        let secret: NSData?
        let isMoved: Bool
    }

    private let allowSystemKeychainAccess: Bool
    private let operations: SecurityKeychainOperations

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        processEnvironment: [String: String]? = nil,
        operations: SecurityKeychainOperations? = nil
    ) {
        let effectiveProcessEnvironment = operations == nil
            ? ProcessInfo.processInfo.environment
            : (processEnvironment ?? ProcessInfo.processInfo.environment)
        allowSystemKeychainAccess = Self.isSystemKeychainAccessAllowed(environment: environment)
            && Self.isSystemKeychainAccessAllowed(environment: effectiveProcessEnvironment)
        self.operations = operations ?? .system
    }

    static func isSystemKeychainAccessAllowed(environment: [String: String]) -> Bool {
        if !HostAppBootstrap.isRunningUnderTests(environment: environment) {
            return true
        }
        return environment[allowUnderTestsEnvironmentKey] == "1"
    }

    func hasData(service: String, account: String) throws(NetworkAdapterError) -> Bool {
        try requireSystemKeychainAccessAllowed()
        guard try loginRecord(service: service, account: account, readsSecret: false) != nil else {
            try requireNoRecordOfANewerVersion(service: service, account: account)
            return false
        }
        return true
    }

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        try requireSystemKeychainAccessAllowed()
        return try readStored(service: service, account: account) as Data?
    }

    func readSecretData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        try requireSystemKeychainAccessAllowed()
        guard let stored = try readStored(service: service, account: account) else {
            return nil
        }
        let secret = Data(bytes: stored.bytes, count: stored.length)
        memset_s(UnsafeMutableRawPointer(mutating: stored.bytes), stored.length, 0, stored.length)
        return secret
    }

    func writeData(
        _ data: Data,
        service: String,
        account: String,
        accessibleAfterFirstUnlock: Bool
    ) throws(NetworkAdapterError) {
        try requireSystemKeychainAccessAllowed()
        guard try !isMoved(service: service, account: account) else {
            throw Self.savedByANewerVersion
        }
        let query = KeychainPartition.login.query(service: service, account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibleAfterFirstUnlock
                ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = operations.update(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard KeychainPartition.login.isAbsent(updateStatus) else {
            throw .peerPersistenceFailed("Keychain update failed with status \(updateStatus)")
        }
        let addStatus = operations.add(query.merging(attributes) { $1 } as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw .peerPersistenceFailed("Keychain add failed with status \(addStatus)")
        }
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        try requireSystemKeychainAccessAllowed()
        let movedCopy = delete(service: service, account: account, from: .dataProtection)
        if movedCopy != errSecSuccess, movedCopy != errSecItemNotFound,
           try isMoved(service: service, account: account) {
            throw movedCopy == errSecMissingEntitlement
                ? Self.savedByANewerVersion
                : .peerPersistenceFailed("Keychain delete failed with status \(movedCopy)")
        }
        let loginCopy = delete(service: service, account: account, from: .login)
        for (partition, status) in [(KeychainPartition.dataProtection, movedCopy), (.login, loginCopy)]
            where status != errSecSuccess && !partition.isAbsent(status) {
            throw .peerPersistenceFailed("Keychain delete failed with status \(status)")
        }
    }

    func readDataProtection(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        try requireSystemKeychainAccessAllowed()
        var query = KeychainPartition.dataProtection.query(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = operations.copyMatching(query as CFDictionary, &result)
        if KeychainPartition.dataProtection.isAbsent(status) {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw .peerPersistenceFailed("Data Protection Keychain read failed with status \(status)")
        }
        return data
    }

    func writeDataProtection(_ data: Data, service: String, account: String) throws(NetworkAdapterError) {
        try requireSystemKeychainAccessAllowed()
        let query = KeychainPartition.dataProtection.query(service: service, account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = operations.update(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw .peerPersistenceFailed("Data Protection Keychain update failed with status \(updateStatus)")
        }
        let addStatus = operations.add(query.merging(attributes) { $1 } as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw .peerPersistenceFailed("Data Protection Keychain add failed with status \(addStatus)")
        }
    }

    func deleteDataProtection(service: String, account: String) throws(NetworkAdapterError) {
        try requireSystemKeychainAccessAllowed()
        let status = delete(service: service, account: account, from: .dataProtection)
        guard status == errSecSuccess || KeychainPartition.dataProtection.isAbsent(status) else {
            throw .peerPersistenceFailed("Data Protection Keychain delete failed with status \(status)")
        }
    }

    private func delete(service: String, account: String, from partition: KeychainPartition) -> OSStatus {
        operations.delete(partition.query(service: service, account: account) as CFDictionary)
    }

    private func isMoved(service: String, account: String) throws(NetworkAdapterError) -> Bool {
        try loginRecord(service: service, account: account, readsSecret: false)?.isMoved ?? false
    }

    private func requireSystemKeychainAccessAllowed() throws(NetworkAdapterError) {
        guard allowSystemKeychainAccess else {
            throw .peerPersistenceFailed(Self.blockedUnderTestsReason)
        }
    }

    private func readStored(service: String, account: String) throws(NetworkAdapterError) -> NSData? {
        guard let record = try loginRecord(service: service, account: account, readsSecret: true) else {
            try requireNoRecordOfANewerVersion(service: service, account: account)
            return nil
        }
        guard !record.isMoved else {
            throw Self.savedByANewerVersion
        }
        guard let secret = record.secret else {
            throw .peerPersistenceFailed("Keychain read gave no data")
        }
        return secret
    }

    private func loginRecord(
        service: String,
        account: String,
        readsSecret: Bool
    ) throws(NetworkAdapterError) -> LoginRecord? {
        var query = KeychainPartition.login.query(service: service, account: account)
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = readsSecret
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = operations.copyMatching(query as CFDictionary, &result)
        if KeychainPartition.login.isAbsent(status) {
            return nil
        }
        guard status == errSecSuccess, let found = result as? NSDictionary else {
            throw .peerPersistenceFailed("Keychain read failed with status \(status)")
        }
        return LoginRecord(
            secret: found[kSecValueData as String] as? NSData,
            isMoved: found[kSecAttrGeneric as String] as? Data == Self.movedRecordLabel
        )
    }

    private func requireNoRecordOfANewerVersion(service: String, account: String) throws(NetworkAdapterError) {
        var query = KeychainPartition.dataProtection.query(service: service, account: account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = operations.copyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            throw Self.savedByANewerVersion
        }
        guard KeychainPartition.dataProtection.isAbsent(status) else {
            throw .peerPersistenceFailed("Keychain lookup failed with status \(status)")
        }
    }
}
