import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("The system Keychain under tests")
@MainActor
struct HostKeychainUnderTestsTests {
    @Test("No store of the Host reaches the system Keychain under tests [control:host-tests-no-system-keychain]")
    func noStoreReachesTheSystemKeychain() async throws {
        let optInKey = SystemKeychainRecordBackend.allowUnderTestsEnvironmentKey
        #expect(SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(environment: [:]))
        #expect(!SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(
            environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"]
        ))
        #expect(!SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(
            environment: ["XCTestBundlePath": "/tmp/VetroHostTests.xctest"]
        ))
        #expect(!SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(
            environment: ["XCTestSessionIdentifier": "session-1"]
        ))
        #expect(!SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(
            environment: ["XCTestConfigurationFilePath": "/tmp/test", optInKey: "0"]
        ))
        #expect(SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(
            environment: ["XCTestConfigurationFilePath": "/tmp/test", optInKey: "1"]
        ))

        await assertBlockedBackendRecordsZeroSecurityCalls()
        try assertAllowedBackendReachesSecurityOperations()
    }

    @Test(
        "Only the guarded adapter calls the Keychain of macOS, one time for each call [control:host-keychain-adapter]"
    )
    func onlyTheAdapterCallsTheKeychain() throws {
        let host = try HostSources.load(from: "HostMac")
        let adapter = ["Add", "CopyMatching", "Delete", "Update"].map {
            "SystemKeychainRecordBackend.swift: Sec" + "Item\($0)"
        }
        #expect(host.keychainCalls == adapter)
        #expect(try HostSources.load(from: "HostMacTests").keychainCalls.isEmpty)
        for file in ["HostIdentityStore.swift", "SystemKeychainRecordBackend.swift"] {
            let planted = host.adding("_ = Security.Sec" + "ItemDelete(query)", to: file)
            #expect(planted.keychainCalls == (adapter + ["\(file): Sec" + "ItemDelete"]).sorted())
        }
    }

    private func assertBlockedBackendRecordsZeroSecurityCalls() async {
        let optInKey = SystemKeychainRecordBackend.allowUnderTestsEnvironmentKey
        let expectedError = NetworkAdapterError.peerPersistenceFailed(
            SystemKeychainRecordBackend.blockedUnderTestsReason
        )
        let recorder = RecordingSecurityKeychainOperations()
        let blockedBackend = SystemKeychainRecordBackend(
            environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
            processEnvironment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
            operations: recorder.operations
        )
        #expect(throws: expectedError) {
            _ = try blockedBackend.readData(service: "svc", account: "acct")
        }
        #expect(throws: expectedError) {
            try blockedBackend.writeData(Data([0x01]), service: "svc", account: "acct")
        }
        #expect(throws: expectedError) {
            try blockedBackend.deleteData(service: "svc", account: "acct")
        }
        await assertAllFiveHostStoresThrow(expectedError, with: blockedBackend)

        let spoofedBackend = SystemKeychainRecordBackend(
            environment: [:],
            processEnvironment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
            operations: recorder.operations
        )
        #expect(throws: expectedError) {
            _ = try spoofedBackend.readData(service: "svc", account: "acct")
        }
        #expect(recorder.counts == SecurityOperationCounts())

        if ProcessInfo.processInfo.environment[optInKey] != "1" {
            #expect(throws: expectedError) {
                _ = try SystemKeychainRecordBackend().readData(service: "svc", account: "acct")
            }
            #expect(throws: expectedError) {
                _ = try SystemKeychainRecordBackend(
                    environment: [:],
                    processEnvironment: [:]
                ).readData(service: "svc", account: "acct")
            }
        }
    }

    private func assertAllowedBackendReachesSecurityOperations() throws {
        let recorder = RecordingSecurityKeychainOperations()
        let allowedBackend = SystemKeychainRecordBackend(
            environment: [:],
            processEnvironment: [:],
            operations: recorder.operations
        )
        #expect(try allowedBackend.readData(service: "svc", account: "acct") == nil)
        try allowedBackend.writeData(Data([0x01]), service: "svc", account: "acct")
        try allowedBackend.deleteData(service: "svc", account: "acct")
        #expect(recorder.counts == SecurityOperationCounts(copyMatching: 3, update: 1, add: 1, delete: 2))
    }

    private func assertAllFiveHostStoresThrow(
        _ expectedError: NetworkAdapterError,
        with backend: any KeychainRecordBackend
    ) async {
        #expect(throws: expectedError) {
            _ = try HostIdentityStore(backend: backend).loadOrCreateStaticKey()
        }
        #expect(throws: expectedError) {
            _ = try HostTailnetStateKeyStore(backend: backend).loadOrCreateKey()
        }
        await #expect(throws: expectedError) {
            _ = try await KeychainPeerStore(backend: backend).loadPeers()
        }
        await #expect(throws: expectedError) {
            _ = try await HostRevokeMarks(backend: backend).loadMarks()
        }
        #expect(throws: expectedError) {
            _ = try HostCloudflareConfigStore(backend: backend).loadConfig()
        }
        #expect(throws: HostUnlockPasswordStoreError.keychainUnavailable(
            "Unlock secret is unavailable in the Mac Keychain"
        )) {
            _ = try HostUnlockPasswordStore(backend: backend).loadPassword()
        }
    }
}

private struct SecurityOperationCounts: Equatable, Sendable {
    var copyMatching = 0
    var update = 0
    var add = 0
    var delete = 0
}

private final class RecordingSecurityKeychainOperations: Sendable {
    private let state = Mutex(SecurityOperationCounts())

    var counts: SecurityOperationCounts {
        state.withLock { $0 }
    }

    var operations: SecurityKeychainOperations {
        SecurityKeychainOperations(
            copyMatching: { _, _ in
                self.state.withLock { $0.copyMatching += 1 }
                return SecurityKeychainOperations.statusItemNotFound
            },
            update: { _, _ in
                self.state.withLock { $0.update += 1 }
                return SecurityKeychainOperations.statusItemNotFound
            },
            add: { _, _ in
                self.state.withLock { $0.add += 1 }
                return SecurityKeychainOperations.statusSuccess
            },
            delete: { _ in
                self.state.withLock { $0.delete += 1 }
                return SecurityKeychainOperations.statusSuccess
            }
        )
    }
}
