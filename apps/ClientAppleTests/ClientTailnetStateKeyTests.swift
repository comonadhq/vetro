import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("Client Tailnet State Key")
@MainActor
struct ClientTailnetStateKeyTests {
    @Test("Client Sign Out replaces the saved state key [control:client-state-key-replaced]")
    func signOutReplacesTheSavedStateKey() async throws {
        let stateKeyStore = ClientTailnetStateKeyStore(backend: InMemoryClientKeychainBackend())
        let stateDirectory = try makeNodeStateDirectoryWithStateFile().directory
        let tailnet = try #require(ClientAppBootstrap.makeClientTailnet(
            settings: makeIsolatedTailnetSettings(),
            stateKeyStore: stateKeyStore,
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            stateDirectory: { stateDirectory }
        ))
        let keyBefore = try stateKeyStore.loadOrCreateKey()

        try await tailnet.signOut()

        let keyAfter = try stateKeyStore.loadOrCreateKey()
        #expect(keyAfter != keyBefore)
        #expect(keyAfter.bitCount == 256)
        try FileManager.default.removeItem(at: stateDirectory)
    }
}
