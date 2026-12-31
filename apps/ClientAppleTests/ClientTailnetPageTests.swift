import Foundation
import NetworkAdapters
import Observation
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Tailscale Page", .serialized)
struct ClientTailnetPageTests {
    @Test("One page open pings each paired Host with a saved node ID once, then reads a status that shows Direct")
    func pageOpenPingsEachPairedHostOnceThenReadsStatus() async throws {
        let studio = try TailnetStableNodeID(validating: "nStudio1CNTRL")
        let mini = try TailnetStableNodeID(validating: "nMini2CNTRL")
        let driver = try RecordingTailnetNodeDriver(
            savedStatus: Self.statusWithIdlePeers([(studio, "studio-vetro"), (mini, "mini-vetro")]),
            addressAfterPing: "203.0.113.7:41641"
        )
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        for host in [
            Self.host("Studio Mac", endpoint: "ts://studio-vetro.tail1a2b3.ts.net", id: studio),
            Self.host("Mini", endpoint: "ts://mini-vetro.tail1a2b3.ts.net", id: mini),
            Self.host("Den Mac", endpoint: "lan://192.168.1.30:54321", id: nil)
        ] {
            try await hostStore.saveHost(host)
        }
        let clientTailnet = makeTestClientTailnet(driver: driver)
        let store = try Self.makeStore(
            keychain: keychain,
            clientTailnet: clientTailnet,
            settings: makeIsolatedTailnetSettings()
        )
        await store.loadPairedHosts()
        try await clientTailnet.apply(
            presence: .foreground,
            remoteAccessOn: true,
            hasStoredSignIn: true
        )

        await store.tailnetPageDidOpen()

        let pinged = await driver.calls.compactMap { call -> String? in
            guard case let .ping(node) = call else {
                return nil
            }
            return node.rawValue
        }
        #expect(pinged.sorted() == ["nMini2CNTRL", "nStudio1CNTRL"])
        #expect(store.tailnetPageHosts.map(\.nodeName) == ["mini-vetro", "studio-vetro"])
        #expect(store.tailnetPageHosts.map(\.pathWord) == ["Direct", "Direct"])
    }

    @Test("After Off, a foreground return and a relaunch start no node until On, with no logout and no new sign-in")
    func offKeepsNodeStoppedUntilOnWithoutNewSignIn() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let settings = try makeIsolatedTailnetSettings()
        settings.setHasStoredSignIn(true)
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: makeTestClientTailnet(driver: driver),
            settings: settings
        )
        await store.startDiscoveryAndLoad()
        #expect(await driver.calls.filter { $0 == .start }.count == 1)

        await store.setRemoteAccessOn(false)
        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        let relaunched = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: makeTestClientTailnet(driver: driver),
            settings: settings
        )
        await relaunched.startDiscoveryAndLoad()

        #expect(await driver.calls.filter { $0 == .start }.count == 1)
        #expect(await driver.openNodeSockets == 0)
        #expect(relaunched.tailnetPageStatus().word == "Off")

        await relaunched.setRemoteAccessOn(true)

        let calls = await driver.calls
        #expect(calls.filter { $0 == .start }.count == 2)
        #expect(calls.contains(.logout) == false)
        #expect(calls.contains(.beginInteractiveLogin) == false)
        #expect(await driver.openNodeSockets == 1)
    }

    @Test("Sign In Again on an unreadable state resets the node and clears the stored sign-in")
    func signInAgainResetsTheNodeAndClearsTheStoredSignIn() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus(), startError: .stateUnreadable)
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: makeTestClientTailnet(driver: driver),
            settings: settings
        )
        await store.startDiscoveryAndLoad()

        let didReset = await store.resetTailnetState()
        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)

        #expect(didReset)
        #expect(settings.hasStoredSignIn == false)
        #expect(await driver.calls == [.start, .stop, .stop])
    }

    @discardableResult
    private static func saveStudioOfficeAndDen(in hostStore: PairedHostStore) async throws -> [PairedHostRecord] {
        let hosts = [
            PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: "Studio Mac",
                endpoints: ["lan://192.168.1.20:54321", "ts://studio-vetro.tail1a2b3.ts.net"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: nil,
                stableNodeID: "nStudio1CNTRL"
            ),
            host("Office Mac", endpoint: "ts://office-vetro.tail1a2b3.ts.net", id: nil),
            host("Den Mac", endpoint: "lan://192.168.1.30:54321", id: nil)
        ]
        for host in hosts {
            try await hostStore.saveHost(host)
        }
        return try await hostStore.loadHosts()
    }

    static func statusWithIdlePeers(_ peers: [(TailnetStableNodeID, String)]) throws -> TailnetNodeStatus {
        let signedIn = try signedInClientStatus()
        return TailnetNodeStatus(
            backendState: .running,
            signInURL: nil,
            selfNode: signedIn.selfNode,
            homeRelayRegion: signedIn.homeRelayRegion,
            peers: peers.map { nodeID, nodeName in
                TailnetPeerStatus(
                    stableNodeID: nodeID,
                    hostName: nodeName,
                    dnsName: "\(nodeName).tail1a2b3.ts.net.",
                    pathInput: TailnetPeerPathInput(
                        isOnline: true,
                        currentAddress: nil,
                        peerRelayAddress: nil,
                        isActive: false
                    ),
                    lastPing: nil
                )
            }
        )
    }

    static func host(
        _ name: String,
        endpoint: String,
        id: TailnetStableNodeID?,
        pairedAt: Int64 = 1000
    ) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: name,
            endpoints: [endpoint],
            pairedAtUnixSeconds: pairedAt,
            lastConnectedAtUnixSeconds: nil,
            stableNodeID: id?.rawValue
        )
    }

    static func makeStore(
        keychain: InMemoryClientKeychainBackend,
        clientTailnet: ClientTailnet?,
        settings: ClientTailnetSettings,
        clock: @escaping @Sendable () -> Int64 = { 1500 },
        entitlementAdapter: StoreKitEntitlementAdapter = StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
    ) -> WorkspaceStore {
        WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: entitlementAdapter,
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clock: clock,
            clientTailnet: clientTailnet,
            tailnetSettings: settings,
            networkPathMonitor: nil
        )
    }
}

extension ClientTailnetPageTests {
    @Test("Renew on a key that expired before a restart signs in again on the same state with 0 logout and 0 resets")
    func renewSignsInAgainOnTheSameState() async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/7e57c0de"))
        let driver = try RecordingTailnetNodeDriver(savedStatus: expiredClientStatus(signInURL: signInURL))
        let nodeState = try makeNodeStateDirectoryWithStateFile()
        let clientTailnet = makeTestClientTailnet(driver: driver, stateDirectory: nodeState.directory)
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        settings.setDeviceName("iPhone 17 Pro")
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: clientTailnet,
            settings: settings
        )
        await store.startDiscoveryAndLoad()
        var states = await clientTailnet.stateUpdates().makeAsyncIterator()
        try await store.receiveTailnetState(#require(await states.next()))
        #expect(store.tailnetPageStatus().action == .renew)

        await store.renewTailnetSignIn()

        #expect(await driver.calls == [.start, .beginInteractiveLogin])
        #expect(FileManager.default.fileExists(atPath: nodeState.stateFile.path(percentEncoded: false)))
        #expect(settings.hasStoredSignIn)
    }

    @Test(
        "With the node expired or stopped, Sign Out and Use another account first name 2 of 2 tailnet Hosts",
        arguments: [TailnetNodeState.signedOut(.keyExpired), .stopped]
    )
    func confirmationsNameEachHostWithASavedTailnetRoute(node: TailnetNodeState) async throws {
        let keychain = InMemoryClientKeychainBackend()
        try await Self.saveStudioOfficeAndDen(in: PairedHostStore(backend: keychain))
        let store = try Self.makeStore(
            keychain: keychain,
            clientTailnet: nil,
            settings: makeIsolatedTailnetSettings(hasStoredSignIn: true)
        )
        await store.loadPairedHosts()
        await store.receiveTailnetState(node)

        let signOut = store.tailnetAccountChangeConfirmation(.signOut)
        let useAnotherAccount = store.tailnetAccountChangeConfirmation(.useAnotherAccount)

        let names = ["Office Mac", "Studio Mac"].formatted(.list(type: .and))
        #expect(signOut.hostNames == ["Office Mac", "Studio Mac"])
        #expect(
            String(localized: signOut.message)
                == "This device no longer reaches \(names) through Tailscale. "
                + "Each Mac stays paired and still connects on the same Wi-Fi."
        )
        #expect(useAnotherAccount.hostNames == ["Office Mac", "Studio Mac"])
        #expect(
            String(localized: useAnotherAccount.message)
                == "This device does not reach \(names) through Tailscale until each Mac uses the new account. "
                + "Each Mac stays paired and still connects on the same Wi-Fi."
        )
    }

    @Test("Sign Out signs the node out, clears the stored sign-in and keeps each Pairing with its LAN route")
    func signOutKeepsEachPairingAndLANRoute() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let saved = try await Self.saveStudioOfficeAndDen(in: hostStore)
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let nodeState = try makeNodeStateDirectoryWithStateFile()
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let store = Self.makeStore(
            keychain: keychain,
            clientTailnet: makeTestClientTailnet(driver: driver, stateDirectory: nodeState.directory),
            settings: settings
        )
        await store.startDiscoveryAndLoad()

        await store.signOutOfTailnet()

        #expect(await driver.calls == [.start, .logout, .stop])
        #expect(!FileManager.default.fileExists(atPath: nodeState.stateFile.path(percentEncoded: false)))
        #expect(settings.hasStoredSignIn == false)
        #expect(try await hostStore.loadHosts() == saved)
        #expect(store.pairedHosts == saved)
        #expect(store.tailnetPageStatus().action == .signIn)
    }

    @Test("A policy step that starts during Sign Out waits for it, so the node stays signed out with no stored sign-in")
    func policyStepDuringSignOutWaitsForSignOut() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let nodeState = try makeNodeStateDirectoryWithStateFile()
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: makeTestClientTailnet(driver: driver, stateDirectory: nodeState.directory),
            settings: settings
        )
        await store.startDiscoveryAndLoad()
        let stopGate = FailoverStepGate()
        await driver.holdNextStop(on: stopGate)

        let signingOut = Task { await store.signOutOfTailnet() }
        await stopGate.waitUntilEntered()
        let policyStep = store.enqueueTailnetPolicy(presence: .foreground)
        await stopGate.release()
        await signingOut.value
        await policyStep.value
        let nodeCalls = await driver.calls

        #expect(nodeCalls == [.start, .logout, .stop])
        #expect(!FileManager.default.fileExists(atPath: nodeState.stateFile.path(percentEncoded: false)))
        #expect(settings.hasStoredSignIn == false)
        #expect(store.tailnetNodeState == .signedOut(.notSignedIn))
    }

    @Test("A Sign Out during a held Rename runs after it, so the node stays stopped with no stored sign-in")
    func signOutDuringRenameRunsAfterIt() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let nodeState = try makeNodeStateDirectoryWithStateFile()
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: makeTestClientTailnet(driver: driver, stateDirectory: nodeState.directory),
            settings: settings
        )
        await store.startDiscoveryAndLoad()
        let renameGate = FailoverStepGate()
        await driver.holdNextStop(on: renameGate)

        let renaming = Task { await store.renameTailnetDevice(to: "Studio Phone") }
        await renameGate.waitUntilEntered()
        let signingOut = Task { await store.signOutOfTailnet() }
        await renameGate.release()
        await renaming.value
        await signingOut.value

        #expect(await driver.calls == [.start, .stop, .start, .logout, .stop])
        #expect(await driver.openNodeSockets == 0)
        #expect(settings.hasStoredSignIn == false)
    }

    @Test(
        "A sign-in URL with no local node shows Renew with a saved sign-in and Continue Sign-In on a first sign-in",
        arguments: [true, false]
    )
    func savedSignInTellsExpiryFromAFirstSignIn(hasStoredSignIn: Bool) async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/7e57c0de"))
        let store = try Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: nil,
            settings: makeIsolatedTailnetSettings(hasStoredSignIn: hasStoredSignIn)
        )

        await store.receiveTailnetState(.awaitingLogin(signInURL, reason: .notSignedIn))

        #expect(store.tailnetPageStatus().action == (hasStoredSignIn ? .renew : .continueSignIn(signInURL)))
    }

    @Test("With an expired key, Sign Out is offered, and it stays offered after a Sign Out whose state files stay")
    func signOutStaysOfferedWhileStateFilesStay() async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/7e57c0de"))
        let driver = try RecordingTailnetNodeDriver(savedStatus: expiredClientStatus(signInURL: signInURL))
        let unremovable = try makeNodeStateDirectoryWithStateFile().stateFile
        let clientTailnet = makeTestClientTailnet(driver: driver, stateDirectory: unremovable)
        let store = try Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: clientTailnet,
            settings: makeIsolatedTailnetSettings(hasStoredSignIn: true)
        )
        await store.startDiscoveryAndLoad()
        var states = await clientTailnet.stateUpdates().makeAsyncIterator()
        try await store.receiveTailnetState(#require(await states.next()))
        #expect(store.tailnetPageStatus().action == .renew)
        #expect(store.isTailnetSignOutOffered)

        await store.signOutOfTailnet()

        #expect(store.tailnetSignOutFailure == .stateFilesRemain(.stateUnreadable))
        #expect(FileManager.default.fileExists(atPath: unremovable.path(percentEncoded: false)))
        #expect(store.isTailnetSignOutOffered)
    }

    @Test("A device name that the sign-in sheet saves reaches each observer of the device name on the page")
    func signInSheetDeviceNameReachesThePage() async throws {
        let settings = try makeIsolatedTailnetSettings()
        settings.setDeviceName("iPhone 17 Pro")
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: makeTestClientTailnet(driver: driver),
            settings: settings
        )
        let pageSawNewName = Mutex(false)
        withObservationTracking {
            _ = store.clientDeviceName
        } onChange: {
            pageSawNewName.withLock { $0 = true }
        }

        await store.signInToTailnet(deviceName: "Studio Phone")

        #expect(pageSawNewName.withLock { $0 })
        #expect(store.clientDeviceName == "Studio Phone")
    }

    @Test("A rename keeps one device name for the node and Hello, restarts the node with it and stays after a relaunch")
    func renameStaysAfterRelaunch() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: makeTestClientTailnet(driver: driver),
            settings: settings
        )
        await store.startDiscoveryAndLoad()

        await store.renameTailnetDevice(to: " Studio Phone ")
        let relaunched = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: nil,
            settings: settings
        )

        #expect(relaunched.clientDeviceName == "Studio Phone")
        #expect(relaunched.tailnetSettings.nodeName?.rawValue == "studio-phone-vetro")
        #expect(await driver.startedNodeNames == ["iphone-17-pro-vetro", "studio-phone-vetro"])
        #expect(await driver.calls == [.start, .stop, .start])
    }

    @Test("A Sign In queued before a Rename keeps the renamed name for the node and Hello")
    func signInQueuedBeforeRenameKeepsTheRenamedName() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let settings = try makeIsolatedTailnetSettings(hasStoredSignIn: true)
        settings.setDeviceName("iPhone 17 Pro")
        let store = Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: makeTestClientTailnet(driver: driver),
            settings: settings
        )
        await store.startDiscoveryAndLoad()
        let retryGate = FailoverStepGate()
        await driver.holdNextStop(on: retryGate)

        let retrying = Task { await store.retryTailnetReach(for: nil) }
        await retryGate.waitUntilEntered()
        let signingIn = Task.immediate { @MainActor in await store.signInToTailnet(deviceName: "Den Phone") }
        let renaming = Task { await store.renameTailnetDevice(to: "Studio Phone") }
        await retryGate.release()
        await retrying.value
        await signingIn.value
        await renaming.value

        #expect(store.clientDeviceName == "Studio Phone")
        #expect(settings.nodeName?.rawValue == "studio-phone-vetro")
        #expect(await driver.startedNodeNames.last == "studio-phone-vetro")
    }

    @Test(
        "The expiry hint of a running node counts days by the store clock, with 1 day for the last day",
        arguments: [
            (3 * 86400, "Sign-in expires in 3 days"),
            (3600, "Sign-in expires in 1 day")
        ] as [(Int64, String?)]
    )
    func expiryHintCountsDaysByTheStoreClock(secondsLeft: Int64, hint: String?) async throws {
        let now: Int64 = 1_800_000_000
        let store = try Self.makeStore(
            keychain: InMemoryClientKeychainBackend(),
            clientTailnet: nil,
            settings: makeIsolatedTailnetSettings(),
            clock: { now }
        )
        let node = try #require(signedInClientStatus().selfNode)

        await store.receiveTailnetState(.running(TailnetSelf(
            stableNodeID: node.stableNodeID,
            nodeName: node.nodeName,
            account: node.account,
            addresses: node.addresses,
            keyExpiry: Date(timeIntervalSince1970: TimeInterval(now + secondsLeft))
        )))

        #expect(store.tailnetExpiryHint.map { String(localized: $0.title) } == hint)
    }
}
