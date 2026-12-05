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

    @Test("A device that awaits approval keeps Sign Out through a background stop and a relaunch until a Sign Out")
    func approvalWaitKeepsSignOutThroughAStopAndARelaunch() async throws {
        let driver = RecordingTailnetNodeDriver(savedStatus: TailnetNodeStatus(
            backendState: .needsMachineAuth,
            signInURL: nil,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        ))
        let nodeState = try makeNodeStateDirectoryWithStateFile()
        let clientTailnet = makeTestClientTailnet(driver: driver, stateDirectory: nodeState.directory)
        let settings = try makeIsolatedTailnetSettings()
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: clientTailnet,
            settings: settings
        )
        await store.startDiscoveryAndLoad()
        await store.signInToTailnet(deviceName: "iPhone 17 Pro")
        var approvalStates = await clientTailnet.stateUpdates().makeAsyncIterator()
        try await store.receiveTailnetState(#require(await approvalStates.next()))
        #expect(store.tailnetNodeState == .awaitingApproval)

        await store.handleScenePhaseChange(.background)
        var stopStates = await clientTailnet.stateUpdates().makeAsyncIterator()
        try await store.receiveTailnetState(#require(await stopStates.next()))
        let isOfferedAfterStop = store.isTailnetSignOutOffered
        let relaunched = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: nil,
            settings: settings
        )
        let isOfferedAfterRelaunch = relaunched.isTailnetSignOutOffered
        await store.signOutOfTailnet()

        #expect(isOfferedAfterStop)
        #expect(isOfferedAfterRelaunch)
        #expect(await driver.calls == [.start, .beginInteractiveLogin, .stop, .start, .logout, .stop])
        #expect(store.isTailnetSignOutOffered == false)
    }
}
