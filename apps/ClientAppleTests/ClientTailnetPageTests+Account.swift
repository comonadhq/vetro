import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

extension ClientTailnetPageTests {
    @Test(
        "A sign-in after an incomplete Sign Out offers Sign Out while the node awaits approval, not the browser",
        arguments: [(TailnetBackendState.needsMachineAuth, true), (.needsLogin, false)]
    )
    func signInAfterIncompleteSignOutOffersSignOutWhileAwaitingApproval(
        backendState: TailnetBackendState,
        isSignOutOffered: Bool
    ) async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/7e57c0de"))
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let unremovable = try makeNodeStateDirectoryWithStateFile().stateFile
        let clientTailnet = makeTestClientTailnet(driver: driver, stateDirectory: unremovable)
        let store = try Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: clientTailnet,
            settings: makeIsolatedTailnetSettings(hasStoredSignIn: true)
        )
        await store.startDiscoveryAndLoad()
        await store.signOutOfTailnet()
        #expect(store.tailnetSignOutFailure == .stateFilesRemain(.stateUnreadable))
        await driver.report(TailnetNodeStatus(
            backendState: backendState,
            signInURL: signInURL,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        ))

        await store.signInToTailnet(deviceName: "iPhone 17 Pro")
        var states = await clientTailnet.stateUpdates().makeAsyncIterator()
        try await store.receiveTailnetState(#require(await states.next()))

        let nodeState: TailnetNodeState = isSignOutOffered
            ? .awaitingApproval
            : .awaitingLogin(signInURL, reason: .notSignedIn)
        #expect(store.tailnetNodeState == nodeState)
        #expect(store.isTailnetSignOutOffered == isSignOutOffered)
    }
}
