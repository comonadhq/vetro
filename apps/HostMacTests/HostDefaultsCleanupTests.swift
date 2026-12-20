import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Test Defaults Plist Cleanup")
@MainActor
struct HostDefaultsCleanupTests {
    private static let testSuitePrefixes = [
        "vetro-host-tailnet-tests-",
        "remote-setup-",
        "settings-launch-",
        "uk.co.comonad.vetro.host.test-host",
        "vetro-screen-"
    ]

    @Test(
        "Host test defaults helpers leave zero plist files in Preferences [control:host-tests-leave-zero-plists]"
    )
    func hostTestDefaultsHelpersLeaveZeroPlists() throws {
        let before = try vetrosTestPlistFilesInPreferences()

        let privateSettings = makePrivateHostTailnetSettings()
        privateSettings.setHasStoredSignIn(true)
        try privateSettings.setNodeName(TailnetNodeName(validating: "private-vetro"))

        let isolatedSettings = try makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        try isolatedSettings.setNodeName(TailnetNodeName(validating: "isolated-vetro"))

        _ = try RemoteAccessFixture.signedIn.makeHost()

        try withPrivateTestDefaults(prefix: "remote-setup") { defaults in
            let host = makeRemoteSetupHost(hostTailnet: nil)
            _ = HostAppBootstrap.claimFirstLaunchRemoteSetup(
                for: host,
                environment: [:],
                userDefaults: defaults
            )
            _ = HostSettingsPane.firstLaunchPane(for: host, environment: [:], userDefaults: defaults)
            _ = HostAppBootstrap.makeInitialController(
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
                liveDefaults: defaults
            )
        }

        let after = try vetrosTestPlistFilesInPreferences()
        let leaked = after.subtracting(before).sorted()
        #expect(leaked.isEmpty, "Leaked Host test plist files: \(leaked)")
    }

    @Test("Two private Host tailnet settings instances never share values")
    func privateHostTailnetSettingsStayIsolated() throws {
        let first = try makeIsolatedHostTailnetSettings()
        let second = try makeIsolatedHostTailnetSettings()

        first.setHasStoredSignIn(true)
        try first.setNodeName(TailnetNodeName(validating: "first-mac-vetro"))

        #expect(first.hasStoredSignIn)
        #expect(first.nodeName?.rawValue == "first-mac-vetro")
        #expect(second.hasStoredSignIn == false)
        #expect(second.nodeName == nil)
    }

    @Test("Zero HostMacTests source files touch the standard defaults suite")
    func zeroHostTestFilesReferenceStandardDefaults() throws {
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let forbidden = "UserDefaults." + "standard"
        let enumerator = try #require(FileManager.default.enumerator(
            at: testsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ))
        var offenders: [String] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            if source.contains(forbidden) {
                offenders.append(fileURL.lastPathComponent)
            }
        }
        #expect(offenders.isEmpty, "Host tests touching standard defaults: \(offenders)")
    }

    @Test("Zero HostMacTests source files touch system Keychain by default [control:host-tests-no-system-keychain]")
    func zeroHostTestFilesTouchSystemKeychainByDefault() async throws {
        try assertSecurityKeychainChokepointInSources()
        try await assertSystemKeychainBackendBlocksUnderTests()
    }

    private func assertSecurityKeychainChokepointInSources() throws {
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let hostMacDirectory = testsDirectory.deletingLastPathComponent()
            .appendingPathComponent("HostMac", isDirectory: true)
        let secItemToken = "Sec" + "Item"
        let secKeychainToken = "Sec" + "Keychain"
        let forbiddenTokens = [secItemToken, secKeychainToken]

        let testScan = try filesContaining(tokens: forbiddenTokens, in: testsDirectory)
        #expect(testScan.scannedCount > 0)
        #expect(testScan.matchingPaths.isEmpty, "Host tests calling Security Keychain APIs: \(testScan.matchingPaths)")

        let hostScan = try filesContaining(tokens: forbiddenTokens, in: hostMacDirectory)
        #expect(hostScan.scannedCount > 0)
        #expect(
            hostScan.matchingPaths == ["Security/SystemKeychainRecordBackend.swift"],
            "Security Keychain APIs outside SystemKeychainRecordBackend: \(hostScan.matchingPaths)"
        )

        let backendSource = try String(
            contentsOf: hostMacDirectory.appendingPathComponent("Security/SystemKeychainRecordBackend.swift"),
            encoding: .utf8
        )
        let expectedSystemAdapter = [
            "    fileprivate static let system = SecurityKeychainOperations(",
            "        copyMatching: { \(secItemToken)CopyMatching($0, $1) },",
            "        update: { \(secItemToken)Update($0, $1) },",
            "        add: { \(secItemToken)Add($0, $1) },",
            "        delete: { \(secItemToken)Delete($0) }",
            "    )"
        ].joined(separator: "\n")
        #expect(occurrenceCount(of: expectedSystemAdapter, in: backendSource) == 1)
        let outsideAdapter = backendSource
            .replacingOccurrences(of: expectedSystemAdapter, with: "")
            .replacingOccurrences(of: "err" + secItemToken + "NotFound", with: "")
        #expect(occurrenceCount(of: secItemToken, in: outsideAdapter) == 0)
        #expect(occurrenceCount(of: secKeychainToken, in: backendSource) == 0)
    }

    private func assertSystemKeychainBackendBlocksUnderTests() async throws {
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
            useDataProtectionKeychain: false,
            environment: [:],
            processEnvironment: [:],
            operations: recorder.operations
        )
        #expect(try allowedBackend.readData(service: "svc", account: "acct") == nil)
        try allowedBackend.writeData(Data([0x01]), service: "svc", account: "acct")
        try allowedBackend.deleteData(service: "svc", account: "acct")
        #expect(recorder.counts == SecurityOperationCounts(copyMatching: 1, update: 1, add: 1, delete: 1))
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

    private func filesContaining(
        tokens: [String],
        in directory: URL
    ) throws -> (scannedCount: Int, matchingPaths: [String]) {
        let rootPath = directory.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let enumerator = try #require(FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ))
        var scannedCount = 0
        var matches: [String] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            scannedCount += 1
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            if tokens.contains(where: { source.contains($0) }) {
                let fullPath = fileURL.standardizedFileURL.path
                let relative = fullPath.hasPrefix(prefix) ? String(fullPath.dropFirst(prefix.count)) : fullPath
                matches.append(relative)
            }
        }
        return (scannedCount, matches.sorted())
    }

    private func occurrenceCount(of token: String, in text: String) -> Int {
        var count = 0
        var searchStart = text.startIndex
        while let range = text.range(of: token, range: searchStart ..< text.endIndex) {
            count += 1
            searchStart = range.upperBound
        }
        return count
    }

    private func vetrosTestPlistFilesInPreferences() throws -> Set<String> {
        let prefsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: prefsDir.path)
        return Set(files.filter { name in
            name.hasSuffix(".plist") && Self.testSuitePrefixes.contains { name.hasPrefix($0) }
        })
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
