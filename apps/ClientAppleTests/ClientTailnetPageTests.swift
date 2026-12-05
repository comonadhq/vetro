import Foundation
import NetworkAdapters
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
            tier: .personal,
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

    private static func statusWithIdlePeers(_ peers: [(TailnetStableNodeID, String)]) throws -> TailnetNodeStatus {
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

    private static func host(_ name: String, endpoint: String, id: TailnetStableNodeID?) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: name,
            endpoints: [endpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            stableNodeID: id?.rawValue
        )
    }

    private static func makeStore(
        keychain: InMemoryClientKeychainBackend,
        clientTailnet: ClientTailnet,
        settings: ClientTailnetSettings
    ) -> WorkspaceStore {
        WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clock: { 1500 },
            clientTailnet: clientTailnet,
            tailnetSettings: settings,
            networkPathMonitor: nil
        )
    }
}
