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

struct SystemKeychainRecordBackend: KeychainRecordBackend {
    static let allowUnderTestsEnvironmentKey = "VETRO_RUN_SYSTEM_KEYCHAIN_TESTS"
    static let blockedUnderTestsReason =
        "System Keychain access is blocked under tests unless VETRO_RUN_SYSTEM_KEYCHAIN_TESTS=1"

    private let useDataProtectionKeychain: Bool
    private let allowSystemKeychainAccess: Bool
    private let operations: SecurityKeychainOperations

    init(
        useDataProtectionKeychain: Bool? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        processEnvironment: [String: String]? = nil,
        operations: SecurityKeychainOperations? = nil
    ) {
        let effectiveProcessEnvironment = operations == nil
            ? ProcessInfo.processInfo.environment
            : (processEnvironment ?? ProcessInfo.processInfo.environment)
        let allowed = Self.isSystemKeychainAccessAllowed(environment: environment)
            && Self.isSystemKeychainAccessAllowed(environment: effectiveProcessEnvironment)
        allowSystemKeychainAccess = allowed
        self.useDataProtectionKeychain = useDataProtectionKeychain
            ?? (allowed ? Self.processSupportsDataProtectionKeychain() : false)
        self.operations = operations ?? .system
    }

    static func isSystemKeychainAccessAllowed(environment: [String: String]) -> Bool {
        if !HostAppBootstrap.isRunningUnderTests(environment: environment) {
            return true
        }
        return environment[allowUnderTestsEnvironmentKey] == "1"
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

    func hasData(service: String, account: String) throws(NetworkAdapterError) -> Bool {
        try requireSystemKeychainAccessAllowed()
        return try hasData(service: service, account: account, useDataProtection: useDataProtectionKeychain)
    }

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        try requireSystemKeychainAccessAllowed()
        return try readStored(service: service, account: account, useDataProtection: useDataProtectionKeychain) as Data?
    }

    func readSecretData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        try requireSystemKeychainAccessAllowed()
        guard let stored = try readStored(
            service: service,
            account: account,
            useDataProtection: useDataProtectionKeychain
        ) else {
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
        let accessibility: CFString = accessibleAfterFirstUnlock
            ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        try writeData(
            data,
            service: service,
            account: account,
            useDataProtection: useDataProtectionKeychain,
            accessibility: accessibility
        )
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        try requireSystemKeychainAccessAllowed()
        try deleteData(service: service, account: account, useDataProtection: useDataProtectionKeychain)
    }

    private func requireSystemKeychainAccessAllowed() throws(NetworkAdapterError) {
        guard allowSystemKeychainAccess else {
            throw .peerPersistenceFailed(Self.blockedUnderTestsReason)
        }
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

    private func hasData(
        service: String,
        account: String,
        useDataProtection: Bool
    ) throws(NetworkAdapterError) -> Bool {
        var query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = operations.copyMatching(query as CFDictionary, &result)
        if status == errSecMissingEntitlement, useDataProtection {
            return try hasData(service: service, account: account, useDataProtection: false)
        }
        if status == errSecItemNotFound {
            return false
        }
        guard status == errSecSuccess else {
            throw .peerPersistenceFailed("Keychain lookup failed with status \(status)")
        }
        return true
    }

    private func readStored(
        service: String,
        account: String,
        useDataProtection: Bool
    ) throws(NetworkAdapterError) -> NSData? {
        var query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = operations.copyMatching(query as CFDictionary, &result)
        if status == errSecMissingEntitlement, useDataProtection {
            return try readStored(service: service, account: account, useDataProtection: false)
        }
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? NSData else {
            throw .peerPersistenceFailed("Keychain read failed with status \(status)")
        }
        return data
    }

    private func writeData(
        _ data: Data,
        service: String,
        account: String,
        useDataProtection: Bool,
        accessibility: CFString
    ) throws(NetworkAdapterError) {
        let query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibility
        ]
        let updateStatus = operations.update(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecMissingEntitlement, useDataProtection {
            try writeData(
                data,
                service: service,
                account: account,
                useDataProtection: false,
                accessibility: accessibility
            )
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
        addQuery[kSecAttrAccessible as String] = accessibility
        let addStatus = operations.add(addQuery as CFDictionary, nil)
        if addStatus == errSecMissingEntitlement, useDataProtection {
            try writeData(
                data,
                service: service,
                account: account,
                useDataProtection: false,
                accessibility: accessibility
            )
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
        if useDataProtection {
            let dpQuery = baseQuery(service: service, account: account, useDataProtection: true)
            let dpStatus = operations.delete(dpQuery as CFDictionary)
            let dpFailed = dpStatus != errSecSuccess && dpStatus != errSecItemNotFound
            let legacyQuery = baseQuery(service: service, account: account, useDataProtection: false)
            let legacyStatus = operations.delete(legacyQuery as CFDictionary)
            if dpFailed {
                throw .peerPersistenceFailed("Keychain delete failed with status \(dpStatus)")
            }
            guard legacyStatus == errSecSuccess || legacyStatus == errSecItemNotFound else {
                throw .peerPersistenceFailed("Keychain delete failed with status \(legacyStatus)")
            }
            return
        }
        let query = baseQuery(service: service, account: account, useDataProtection: false)
        let status = operations.delete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw .peerPersistenceFailed("Keychain delete failed with status \(status)")
        }
    }
}
