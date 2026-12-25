import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@Suite("Host Sharing Choice, Goal and Pass")
@MainActor
struct HostSharingTests {
    struct GoalRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let input: SharingGoalInput
        let goal: SharingGoal
    }

    @Test(
        "The goal follows the owner, the paired devices and the open setup work [control:host-share-goal]",
        arguments: [
            GoalRow(
                testDescription: "on, 1 device",
                input: .init(wish: .on, devices: .loaded(count: 1)),
                goal: .listen
            ),
            GoalRow(testDescription: "on, 0 devices", input: .init(wish: .on, devices: .loaded(count: 0)), goal: .stop),
            GoalRow(
                testDescription: "on, 0 devices, Pair Device is open",
                input: .init(wish: .on, devices: .loaded(count: 0), setupWork: [.pairing]),
                goal: .listen
            ),
            GoalRow(
                testDescription: "on, 0 devices, a Session is active",
                input: .init(wish: .on, devices: .loaded(count: 0), hasSession: true),
                goal: .listen
            ),
            GoalRow(
                testDescription: "on, 0 devices, a Quick Tunnel",
                input: .init(wish: .on, devices: .loaded(count: 0), hasTemporaryTunnel: true),
                goal: .listen
            ),
            GoalRow(testDescription: "on, unreadable", input: .init(wish: .on, devices: .unreadable), goal: .keep),
            GoalRow(
                testDescription: "on, newer version",
                input: .init(wish: .on, devices: .savedByANewerVersion),
                goal: .keep
            ),
            GoalRow(testDescription: "on, unread", input: .init(wish: .on, devices: .unread), goal: .keep),
            GoalRow(
                testDescription: "off, with each other reason to listen",
                input: .init(
                    wish: .off,
                    devices: .loaded(count: 2),
                    setupWork: [.pairing, .remoteAccess, .updateResume],
                    hasSession: true
                ),
                goal: .stop
            ),
            GoalRow(testDescription: "not set", input: .init(wish: .notSet, devices: .loaded(count: 1)), goal: .stop),
            GoalRow(
                testDescription: "not set, after an update from the phone",
                input: .init(wish: .notSet, devices: .loaded(count: 1), setupWork: [.updateResume]),
                goal: .listen
            )
        ]
    )
    func goal(row: GoalRow) {
        #expect(sharingGoal(for: row.input) == row.goal)
    }

    @Test("With sharing on and a paired phone, the launch alone starts sharing [control:host-share-launch]")
    func launchStartsSharing() async throws {
        let controller = try makeController(settings: .inMemory(wish: .on), peers: [makePeer()])

        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())

        #expect(controller.isHosting)
        #expect(controller.listeningPort != nil)
        await controller.stopHosting()
    }

    @Test("A stop by the owner stays off after the next launch, and a quit does not [control:host-share-owner-stop]")
    func ownerStopStaysOff() async throws {
        let settings = HostSharingSettings.inMemory(wish: .on)
        let first = try makeController(settings: settings, peers: [makePeer()])
        await first.startManagingSharing(networkPaths: NoNetworkUpdates())
        await first.shutdownForTermination()

        let afterQuit = try makeController(settings: settings, peers: [makePeer()])
        await afterQuit.startManagingSharing(networkPaths: NoNetworkUpdates())
        let sharesAfterQuit = afterQuit.isHosting
        await afterQuit.turnSharingOff()
        let sharesAfterStop = afterQuit.isHosting
        await afterQuit.shutdownForTermination()

        let afterStop = try makeController(settings: settings, peers: [makePeer()])
        await afterStop.startManagingSharing(networkPaths: NoNetworkUpdates())
        await #expect(throws: NetworkAdapterError.self) {
            try await afterStop.startHostingForRemoteSignIn()
        }

        #expect(sharesAfterQuit)
        #expect(!sharesAfterStop)
        #expect(!afterStop.isHosting)
    }

    @Test("With 0 paired phones, the Mac listens only while Pair Device is open [control:host-share-no-device]")
    func noDeviceListensOnlyForPairing() async throws {
        let store = InMemoryPeerStore()
        let controller = makeController(settings: .inMemory(wish: .on), store: store)
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        let atLaunch = controller.isHosting
        await controller.beginSharingSetupWork(.pairing)
        let whilePairing = controller.isHosting
        await controller.endSharingSetupWork(.pairing)
        let afterPairing = controller.isHosting

        await controller.beginSharingSetupWork(.pairing)
        let pairingPort = controller.listeningPort
        let peer = try makePeer()
        try await store.savePeer(peer)
        await controller.endSharingSetupWork(.pairing)
        let portWithOneDevice = controller.listeningPort
        try await controller.revokePeer(peer)

        #expect([atLaunch, whilePairing, afterPairing] == [false, true, false])
        #expect(pairingPort != nil)
        #expect(portWithOneDevice == pairingPort)
        #expect(!controller.isHosting)
    }

    @Test("A new start of sharing on the same page listens again with no phone [control:host-share-same-page]")
    func newStartOnTheSamePageListens() async {
        let controller = makeController(settings: .inMemory(wish: .on), store: InMemoryPeerStore())
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        await controller.remoteSetupDidOpen()

        await controller.turnSharingOff()
        let sharesAfterTheStop = controller.isHosting
        await controller.turnSharingOn()

        #expect(!sharesAfterTheStop)
        #expect(controller.isHosting)
        await controller.stopHosting()
    }

    @Test("After an update from the phone, the setup ends the one-time start [control:host-share-update-resume]")
    func setupEndsTheStartAfterAnUpdate() async throws {
        let peer = try makePeer()
        let controller = makeController(settings: .inMemory(), peers: [peer])
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        await controller.beginSharingSetupWork(.updateResume)
        let sharesBeforeTheSetup = controller.isHosting

        await controller.turnSharingOn()
        let sharesAfterTheSetup = controller.isHosting
        try await controller.revokePeer(peer)

        #expect([sharesBeforeTheSetup, sharesAfterTheSetup] == [true, true])
        #expect(!controller.isHosting)
    }

    @Test("With no phone, an open sign-in keeps the listener when its pane closes [control:host-share-sign-in]")
    func openSignInKeepsTheListener() async {
        let controller = makeController(settings: .inMemory(wish: .on), peers: [])
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        await controller.remoteSetupDidOpen()
        let sharesWithThePane = controller.isHosting
        controller.cloudflareSignInAttemptID = UUID()

        await controller.remoteSetupDidClose()
        let sharesDuringTheSignIn = controller.isHosting
        controller.cloudflareSignInAttemptID = nil
        await controller.endRemoteAccessSetupIfDone()

        #expect([sharesWithThePane, sharesDuringTheSignIn] == [true, true])
        #expect(!controller.isHosting)
    }

    @Test("A device list that cannot be read starts sharing at the next try [control:host-share-read-retry]")
    func unreadableListRetries() async throws {
        let keychain = StubIdentityKeychainBackend()
        let store = KeychainPeerStore(backend: keychain)
        try await store.savePeer(makePeer())
        keychain.setFailError(.peerPersistenceFailed("the Keychain is locked"))
        let controller = makeController(settings: .inMemory(wish: .on), store: store)
        controller.sharingRetryDelay = .milliseconds(20)

        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        let devicesAtLaunch = controller.sharing.devices
        keychain.setFailError(nil)
        try await waitUntilMain { controller.isHosting }

        #expect(devicesAtLaunch == .unreadable)
        await controller.stopHosting()
    }

    @Test(
        "While the Host listens, an unreadable device list is read again [control:host-share-read-again]",
        arguments: [true, false]
    )
    func unreadableListIsReadAgain(isPairing: Bool) async throws {
        let keychain = StubIdentityKeychainBackend()
        let store = KeychainPeerStore(backend: keychain)
        try await store.savePeer(makePeer())
        let controller = makeController(settings: .inMemory(wish: .on), store: store)
        controller.sharingRetryDelay = .milliseconds(20)
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        keychain.setFailError(.peerPersistenceFailed("the Keychain is locked"))

        if isPairing {
            await controller.beginSharingSetupWork(.pairing)
        } else {
            await controller.requestTailnetSignOut()
        }
        let devicesAfterTheFailure = controller.sharing.devices
        keychain.setFailError(nil)
        try await waitUntilMain { controller.sharing.devices == .loaded(count: 1) }

        #expect(devicesAfterTheFailure == .unreadable)
        #expect(controller.isHosting)
        await controller.stopHosting()
    }

    @Test("View-Only stays on after a new launch, and the first input is refused [control:host-share-view-only]")
    func viewOnlyStaysOn() async throws {
        let settings = HostSharingSettings.inMemory(wish: .on)
        let first = try makeController(settings: settings, peers: [makePeer()])
        await first.setViewOnly(true)

        let next = try makeController(settings: settings, peers: [makePeer()])

        #expect(next.isViewOnly)
        #expect(!next.interactivePolicyAllowedMirror.isAllowed())
    }

    @Test(
        "With no Session, a return of Accessibility restores the choice of the owner [control:host-view-only-returns]",
        arguments: [false, true]
    )
    func accessibilityReturnRestoresTheChoice(ownerWantsViewOnly: Bool) async throws {
        let accessibility = StubAccessibilityChecker(trusted: false)
        let settings = HostSharingSettings.inMemory(wish: .on)
        settings.setIsViewOnly(ownerWantsViewOnly)
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: accessibility,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            sharingSettings: settings
        )
        await controller.recheckPermissions()
        let isForced = controller.isForcedViewOnly && controller.isViewOnly

        accessibility.setTrusted(true)
        await controller.recheckPermissions()

        #expect(isForced)
        #expect(controller.isViewOnly == ownerWantsViewOnly)
        #expect(controller.interactivePolicyAllowedMirror.isAllowed() == !ownerWantsViewOnly)
    }

    private func makeController(settings: HostSharingSettings, peers: [PairedPeer]) -> HostSessionController {
        makeController(settings: settings, store: InMemoryPeerStore(initialPeers: peers))
    }

    private func makeController(settings: HostSharingSettings, store: any PeerStore) -> HostSessionController {
        HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: store,
            revokeMarkStore: InMemoryRevokeMarkStore(),
            tailnetSettings: .inMemory(),
            sharingSettings: settings
        )
    }

    private func makePeer() throws -> PairedPeer {
        PairedPeer(id: "phone", name: "Alex iPhone", publicKey: NoisePrivateKey().publicKey, pairedAtUnixSeconds: 100)
    }
}

struct NoNetworkUpdates: NetworkPathMonitoring {
    func updates() -> AsyncStream<NetworkPathSnapshot> {
        AsyncStream { $0.finish() }
    }
}
