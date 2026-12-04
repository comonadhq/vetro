import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Tailnet Join Flow", .serialized)
struct ClientTailnetJoinTests {
    @Test("A LAN Pairing from a QR with a tailnet route completes with no sign-in and then offers sign-in")
    func lanPairingCompletesWithoutSignIn() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let transport = RecordingRouteTransport()
        let store = try makeJoinStore(driver: driver, billing: nil, transport: transport)

        let record = try await store.pairWithQRURI(Self.pairingURI(version: PairingPayload.currentVersion))

        #expect(record.hostName == "Studio Mac")
        #expect(await transport.pairAttempts == [RecordingRouteTransport.DialAttempt(
            host: "192.168.1.20",
            port: 54321
        )])
        #expect(await driver.calls.contains(.beginInteractiveLogin) == false)
        #expect(store.tailnetReach(for: record) == .signIn)
    }

    @Test("Away from the Mac Wi-Fi, a failed LAN Pairing keeps the QR for a tailnet Pairing on Personal only")
    func failedLANPairingKeepsPendingTailnetPairing() async throws {
        let uri = try Self.pairingURI(version: PairingPayload.currentVersion)
        let unreachableLAN = ["192.168.1.20": NetworkAdapterError.connectionFailed("timed out")]
        let personal = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            transport: RecordingRouteTransport(failHosts: unreachableLAN)
        )
        let free = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: CountingStoreKitClient(),
            transport: RecordingRouteTransport(failHosts: unreachableLAN)
        )

        for store in [personal, free] {
            await #expect(throws: ClientPairingError.self) {
                try await store.pairWithQRURI(uri)
            }
        }

        #expect(try personal.pendingTailnetPairing == PendingTailnetPairing(
            uri: uri,
            hostName: "Studio Mac",
            route: TailnetRoute.parse(studioTailnetEndpoint),
            signerLoginName: "alex@example.com",
            expiresAtUnixSeconds: 2000
        ))
        #expect(personal.pendingTailnetPairingStep() == .waitForReach(.signIn))
        #expect(free.pendingTailnetPairing == nil)
    }

    @Test("A Free Client never starts the node, even with a saved sign-in in the foreground")
    func freeClientNeverStartsNode() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let store = try makeJoinStore(driver: driver, billing: CountingStoreKitClient())

        await store.startDiscoveryAndLoad()
        await store.handleScenePhaseChange(.active)

        #expect(await driver.calls.contains(.start) == false)
        #expect(await driver.openNodeSockets == 0)
        #expect(store.tailnetNodeState == .stopped)
        #expect(try await store.tailnetDialEndpoint(TailnetRoute.parse(studioTailnetEndpoint)) == nil)
    }

    @Test("A Personal Client stops the node in the background with 0 node sockets and 0 logout calls")
    func backgroundStopsNode() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let store = try makeJoinStore(driver: driver, billing: nil)
        await store.startDiscoveryAndLoad()
        #expect(await driver.openNodeSockets == 1)
        let endpoint = try await store.tailnetDialEndpoint(TailnetRoute.parse(studioTailnetEndpoint))
        #expect(endpoint == QuicDialEndpoint(host: "127.0.0.1", port: 50001))

        await store.handleScenePhaseChange(.background)

        #expect(await driver.openNodeSockets == 0)
        #expect(await driver.calls.contains(.logout) == false)
        #expect(store.tailnetCommand == .stop)
    }

    @Test("A version 1 QR shows Update Vetro on this Mac and pairs nothing")
    func versionOneQRAsksForHostUpdate() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let transport = RecordingRouteTransport()
        let store = try makeJoinStore(driver: driver, billing: nil, transport: transport)

        let versionOneURI = try Self.pairingURI(version: 1)
        var thrown: ClientPairingError?
        do throws(ClientPairingError) {
            _ = try await store.pairWithQRURI(versionOneURI)
        } catch {
            thrown = error
        }

        #expect(thrown?.userMessage == "Update Vetro on this Mac")
        #expect(await transport.pairAttempts.isEmpty)
        #expect(try await store.hostStore.loadHosts().isEmpty)
    }

    private static func pairingURI(version: Int) throws -> String {
        let payload = try PairingPayload(
            hostPublicKey: NoisePrivateKey().publicKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: ["lan://192.168.1.20:54321", studioTailnetEndpoint],
            hostName: "Studio Mac",
            stableNodeID: "nStudio1CNTRL",
            signerLoginName: "alex@example.com"
        )
        return payload.encodeURI().replacingOccurrences(of: "v=\(PairingPayload.currentVersion)", with: "v=\(version)")
    }

    private func makeJoinStore(
        driver: RecordingTailnetNodeDriver,
        billing: CountingStoreKitClient?,
        transport: RecordingRouteTransport = RecordingRouteTransport()
    ) throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let entitlement = billing.map {
            StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: $0)
        } ?? StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
        return try WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: entitlement,
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in transport },
            clientTailnet: makeTestClientTailnet(driver: driver),
            tailnetSettings: makeIsolatedTailnetSettings(),
            networkPathMonitor: nil
        )
    }
}
