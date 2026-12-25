import Foundation
import NetworkAdapters
import Security
import Testing
@testable import VetroHost

@Suite("The Host keeps its records in the login Keychain")
struct HostKeychainPartitionTests {
    private static let loginData = Data("login".utf8)
    private static let otherData = Data("other".utf8)

    @Test(
        "Each record stays in the login Keychain [control:host-keychain-entitlement-independent]",
        arguments: HostKeychainRecord.all, [true, false]
    )
    func recordComesFromTheLoginKeychain(record: HostKeychainRecord, hasEntitlement: Bool) throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: hasEntitlement)
        let backend = keychain.makeBackend()
        keychain.put(Self.loginData, for: record, in: .login)
        if hasEntitlement {
            keychain.put(Self.otherData, for: record, in: .dataProtection)
        }

        #expect(try backend.readData(service: record.service, account: record.account) == Self.loginData)
        #expect(try backend.readSecretData(service: record.service, account: record.account) == Self.loginData)
        #expect(try backend.hasData(service: record.service, account: record.account))
        let newData = Data("new".utf8)
        try backend.writeData(newData, service: record.service, account: record.account)

        #expect(keychain.data(for: record, in: .login) == newData)
        #expect(keychain.data(for: record, in: .dataProtection) == (hasEntitlement ? Self.otherData : nil))
        try backend.deleteData(service: record.service, account: record.account)
        #expect(keychain.partitions(holding: record).isEmpty)
        #expect(keychain.queriesWithNoChoice == 0)
    }

    @Test(
        "A record that is only in the other Keychain gives an error [control:host-keychain-other-only]",
        arguments: HostKeychainRecord.all
    )
    func recordOnlyInTheOtherKeychainGivesAnError(record: HostKeychainRecord) {
        let keychain = SimulatedDualKeychain()
        let backend = keychain.makeBackend()
        keychain.put(Self.otherData, for: record, in: .dataProtection)
        let error = SystemKeychainRecordBackend.savedByANewerVersion

        #expect(throws: error) { try backend.readData(service: record.service, account: record.account) }
        #expect(throws: error) { try backend.readSecretData(service: record.service, account: record.account) }
        #expect(throws: error) { try backend.hasData(service: record.service, account: record.account) }
    }

    @Test(
        "A record that a newer version moved is never a missing record [control:host-keychain-moved-marker]",
        arguments: HostKeychainRecord.all, [true, false]
    )
    func movedRecordIsNotMissing(record: HostKeychainRecord, hasEntitlement: Bool) throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: hasEntitlement)
        let backend = keychain.makeBackend()
        keychain.put(SystemKeychainRecordBackend.movedRecordMarker, for: record, in: .login)
        keychain.put(Self.otherData, for: record, in: .dataProtection)
        let error = SystemKeychainRecordBackend.savedByANewerVersion

        #expect(throws: error) { try backend.readData(service: record.service, account: record.account) }
        #expect(throws: error) { try backend.readSecretData(service: record.service, account: record.account) }
        #expect(try backend.hasData(service: record.service, account: record.account))
        #expect(throws: NetworkAdapterError.self) {
            try HostIdentityStore(backend: backend, service: record.service, account: record.account)
                .loadOrCreateStaticKey()
        }
        #expect(throws: error) {
            try backend.writeData(Self.loginData, service: record.service, account: record.account)
        }
        #expect(keychain.data(for: record, in: .login) == SystemKeychainRecordBackend.movedRecordMarker)

        guard hasEntitlement else {
            #expect(throws: error) { try backend.deleteData(service: record.service, account: record.account) }
            #expect(keychain.partitions(holding: record) == [.login, .dataProtection])
            return
        }
        try backend.deleteData(service: record.service, account: record.account)
        #expect(keychain.partitions(holding: record).isEmpty)
    }

    @Test("An earlier release refuses the marker as each kind of record [control:host-keychain-marker-unreadable]")
    func markerIsNoRecord() async throws {
        let backend = StubIdentityKeychainBackend()
        for record in HostKeychainRecord.all {
            try backend.writeData(
                SystemKeychainRecordBackend.movedRecordMarker,
                service: record.service,
                account: record.account
            )
        }

        #expect(throws: NetworkAdapterError.self) { try HostIdentityStore(backend: backend).loadOrCreateStaticKey() }
        #expect(throws: NetworkAdapterError.self) { try HostTailnetStateKeyStore(backend: backend).loadOrCreateKey() }
        #expect(throws: NetworkAdapterError.self) { try HostCloudflareConfigStore(backend: backend).loadConfig() }
        #expect(throws: HostUnlockPasswordStoreError.self) {
            try HostUnlockPasswordStore(backend: backend).loadPassword()
        }
        await #expect(throws: NetworkAdapterError.self) { try await KeychainPeerStore(backend: backend).loadPeers() }
        await #expect(throws: NetworkAdapterError.self) { try await HostRevokeMarks(backend: backend).loadMarks() }
    }

    @Test(
        "The Host makes no new key when it cannot rule out an old one [control:host-keychain-no-second-key]",
        arguments: [errSecSuccess, errSecInteractionNotAllowed]
    )
    func noSecondKey(lookupStatus: OSStatus) {
        let keychain = SimulatedDualKeychain()
        keychain.setLookupStatus(lookupStatus, in: .dataProtection)

        #expect(throws: NetworkAdapterError.self) {
            try HostIdentityStore(backend: keychain.makeBackend()).loadOrCreateStaticKey()
        }
        #expect(throws: NetworkAdapterError.self) {
            try HostTailnetStateKeyStore(backend: keychain.makeBackend()).loadOrCreateKey()
        }

        #expect(keychain.partitions(holding: .identity).isEmpty)
        #expect(keychain.partitions(holding: .tailnetKey).isEmpty)
    }

    @Test(
        "A first start makes one key in the login Keychain and keeps it [control:host-keychain-first-start]",
        arguments: [SecurityKeychainOperations.statusItemNotFound, errSecMissingEntitlement]
    )
    func firstStartMakesOneKey(lookupStatus: OSStatus) throws {
        let keychain = SimulatedDualKeychain(
            hasEntitlement: lookupStatus == SecurityKeychainOperations
                .statusItemNotFound
        )
        keychain.setLookupStatus(lookupStatus, in: .dataProtection)
        let store = HostIdentityStore(backend: keychain.makeBackend())

        let key = try store.loadOrCreateStaticKey()

        #expect(try store.loadOrCreateStaticKey().rawRepresentation == key.rawRepresentation)
        #expect(keychain.partitions(holding: .identity) == [.login])
    }
}
