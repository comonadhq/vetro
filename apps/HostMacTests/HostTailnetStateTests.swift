import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("HostMac Tailnet State Folder and State Key")
struct HostTailnetStateTests {
    @Test("The tailnet state folder is only for the owner and stays out of backups [control:host-state-folder-private]")
    func stateFolderIsPrivateAndOutOfBackups() throws {
        let support = try makeSupportDirectory()
        let stateDirectory = support.appending(path: "vetro-test/tailnet")
        try FileManager.default.createDirectory(
            at: stateDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )

        _ = try makeTailnet(
            stateKeyStore: HostTailnetStateKeyStore(backend: StubIdentityKeychainBackend()),
            in: support
        )

        let path = stateDirectory.path(percentEncoded: false)
        let permissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        let values = try URL(filePath: path).resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(permissions == 0o700)
        #expect(values.isExcludedFromBackup == true)
        try FileManager.default.removeItem(at: support)
    }

    @Test("Host Sign Out replaces the saved state key [control:host-state-key-replaced]")
    func signOutReplacesTheSavedStateKey() async throws {
        let support = try makeSupportDirectory()
        let stateKeyStore = HostTailnetStateKeyStore(backend: StubIdentityKeychainBackend())
        let tailnet = try makeTailnet(stateKeyStore: stateKeyStore, in: support)
        let keyBefore = try stateKeyStore.loadOrCreateKey()

        await #expect(throws: TailnetSignOutError.logoutFailed(.notStarted)) {
            try await tailnet.signOut(pairings: InMemoryPeerStore())
        }

        let keyAfter = try stateKeyStore.loadOrCreateKey()
        #expect(keyAfter != keyBefore)
        #expect(keyAfter.bitCount == 256)
        try FileManager.default.removeItem(at: support)
    }

    private func makeSupportDirectory() throws -> URL {
        let support = FileManager.default.temporaryDirectory.appending(path: "vetro-support-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: false)
        return support
    }

    private func makeTailnet(stateKeyStore: HostTailnetStateKeyStore, in support: URL) throws -> HostTailnet {
        try #require(HostAppBootstrap.makeHostTailnet(
            stateKeyStore: stateKeyStore,
            settings: makeIsolatedHostTailnetSettings(),
            driver: HostFakeTailnetDriver(status: .success(signedOutTailnetStatus)),
            supportDirectory: support,
            bundleIdentifier: "vetro-test"
        ))
    }
}
