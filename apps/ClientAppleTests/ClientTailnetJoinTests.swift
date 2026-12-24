import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@MainActor
@Suite("Client Tailnet Join Flow", .serialized)
struct ClientTailnetJoinTests {
    @Test("A LAN Pairing from a QR with a tailnet route completes with no sign-in and then offers sign-in")
    func lanPairingCompletesWithoutSignIn() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let transport = RecordingRouteTransport()
        let store = try makeJoinStore(
            driver: driver,
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: transport
        )

        let record = try await store.pairWithQRURI(Self.pairingURI(version: PairingPayload.currentVersion))

        #expect(record.hostName == "Studio Mac")
        #expect(await transport.pairAttempts == [RecordingRouteTransport.DialAttempt(
            host: "192.168.1.20",
            port: 54321
        )])
        #expect(await driver.calls.contains(.beginInteractiveLogin) == false)
        #expect(store.tailnetReach(for: record) == .signIn)
    }

    @Test("Away from Wi-Fi, a failed LAN Pairing of the first Host keeps the QR for a tailnet Pairing on each tier")
    func failedLANPairingKeepsPendingTailnetPairing() async throws {
        let uri = try Self.pairingURI(version: PairingPayload.currentVersion)
        let unreachableLAN = ["192.168.1.20": NetworkAdapterError.connectionFailed("timed out")]
        let personal = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: RecordingRouteTransport(failHosts: unreachableLAN)
        )
        let free = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: CountingStoreKitClient(),
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: RecordingRouteTransport(failHosts: unreachableLAN)
        )

        for store in [personal, free] {
            await #expect(throws: ClientPairingError.self) {
                try await store.pairWithQRURI(uri)
            }
        }

        let expected = try PendingTailnetPairing(
            uri: uri,
            hostPublicKeyHex: QRScannerAdapter.parseQRURI(uri, nowUnixSeconds: 1500).hostPublicKey.hexString,
            hostName: "Studio Mac",
            route: TailnetRoute.parse(studioTailnetEndpoint),
            signerLoginName: "alex@example.com",
            expiresAtUnixSeconds: 2000,
            deniedNodeLoginName: nil
        )
        for store in [personal, free] {
            #expect(store.pendingTailnetPairing == expected)
            #expect(store.pendingTailnetPairingStep() == .waitForReach(.signIn))
        }
    }

    @Test("A pairing in the open sheet opens the Session with no tap [control:client-pair-root]")
    func pairingInTheSheetOpensTheSession() async throws {
        let transport = RecordingRouteTransport(failHosts: ["192.168.1.20": .connectionFailed("timed out")])
        let store = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: transport
        )
        await store.startDiscoveryAndLoad()
        await store.handleScenePhaseChange(.active)
        _ = try? await store.pairWithQRURI(Self.pairingURI(version: PairingPayload.currentVersion))
        #expect(store.pendingTailnetPairing != nil)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: store))
            window.makeKeyAndVisible()
            store.pairingEntry = PairingEntry()
            try await waitForClientCondition { window.rootViewController?.presentedViewController != nil }
            await store.signInToTailnet(deviceName: "iPhone 18 Pro")

            try await waitForClientCondition(timeout: .seconds(8), label: "the Session") {
                await !transport.connectAttempts.isEmpty
            }
            #expect(store.pairedHosts.count == 1)
            #expect(store.pairingEntry == nil)
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("A Host that refuses a node of another user keeps the QR and names both accounts")
    func hostRefusalOfAnotherUserNamesBothAccounts() async throws {
        let refusingHost = [
            "192.168.1.20": NetworkAdapterError.connectionFailed("timed out"),
            "127.0.0.1": NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
        ]
        let store = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus(loginName: "sam@example.com")),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(hasStoredSignIn: true),
            transport: RecordingRouteTransport(failHosts: refusingHost)
        )
        await store.startDiscoveryAndLoad()
        try await waitUntilStatusArrives(in: store)

        await #expect(throws: ClientPairingError.self) {
            try await store.pairWithQRURI(Self.pairingURI(version: PairingPayload.currentVersion))
        }

        let mismatch = TailnetAccountMismatch(
            nodeLoginName: "sam@example.com",
            nodeTailnet: "tail1a2b3.ts.net",
            hostSignerLoginName: "alex@example.com",
            hostTailnet: "tail1a2b3.ts.net"
        )
        #expect(store.pendingTailnetPairingStep() == .waitForReach(.wrongAccount(mismatch)))
    }

    @Test("A Personal Client starts no node before the sign-in tap, and after one run the next launch starts it")
    func nodeStartsAtLaunchOnlyAfterItRanOnce() async throws {
        let settings = try makeIsolatedTailnetSettings()
        let firstDriver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let firstLaunch = makeJoinStore(driver: firstDriver, billing: nil, tailnetSettings: settings)
        await firstLaunch.startDiscoveryAndLoad()
        await firstLaunch.handleScenePhaseChange(.active)
        let record = try await firstLaunch.pairWithQRURI(Self.pairingURI(version: PairingPayload.currentVersion))
        let callsBeforeSignIn = await firstDriver.calls
        let reachBeforeSignIn = firstLaunch.tailnetReach(for: record)

        await firstLaunch.signInToTailnet(deviceName: "iPhone 17 Pro")
        try await waitUntilNodeRuns(in: firstLaunch)
        let nextDriver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let nextLaunch = makeJoinStore(driver: nextDriver, billing: nil, tailnetSettings: settings)
        await nextLaunch.startDiscoveryAndLoad()

        #expect(callsBeforeSignIn.contains(.start) == false)
        #expect(reachBeforeSignIn == .signIn)
        #expect(await nextDriver.calls == [.start])
    }

    @Test("A Personal Client stops the node in the background with 0 node sockets and 0 logout calls")
    func backgroundStopsNode() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let store = try makeJoinStore(
            driver: driver,
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(hasStoredSignIn: true)
        )
        await store.startDiscoveryAndLoad()
        #expect(await driver.openNodeSockets == 1)
        let endpoint = try await store.tailnetDialEndpoint(TailnetRoute.parse(studioTailnetEndpoint))
        #expect(endpoint == QuicDialEndpoint(host: "127.0.0.1", port: 50001))

        await store.handleScenePhaseChange(.background)

        #expect(await driver.openNodeSockets == 0)
        #expect(await driver.calls.contains(.logout) == false)
        #expect(store.tailnetCommand == .stop)
    }

    @Test("A pairing sends the device name from the tailnet name field, so the Host can tell two phones apart")
    func pairingSendsTheTailnetDeviceName() async throws {
        let settings = try makeIsolatedTailnetSettings()
        let signInStore = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: settings
        )
        await signInStore.handleScenePhaseChange(.active)
        await signInStore.signInToTailnet(deviceName: "Alex iPhone")
        let transport = FakePairingTransport()
        let store = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: settings,
            transportFactory: { _ in transport }
        )

        _ = try await store.pairWithQRURI(Self.pairingURI(version: PairingPayload.currentVersion))

        let sentNames = await transport.pairCalls.map(\.clientName)
        #expect(sentNames == ["Alex iPhone"])
    }

    @Test("A device name over the protocol name limit is cut on a character boundary, so the hello still goes out")
    func longDeviceNameStillSendsTheHello() async throws {
        let transport = RecordingRouteTransport()
        let store = try makeJoinStore(
            driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus()),
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: transport
        )
        await store.handleScenePhaseChange(.active)
        await store.signInToTailnet(deviceName: "Alex " + String(repeating: "\u{E9}", count: 70))
        let record = try await store.pairWithQRURI(Self.pairingURI(version: PairingPayload.currentVersion))

        try await store.connect(to: record)

        let sentHelloNames = await transport.sentFrames.compactMap { frame -> String? in
            guard frame.channel == .control,
                  case let .hello(hello)? = try? ControlMessage.decode(frame.payload)
            else {
                return nil
            }
            return hello.deviceName
        }
        #expect(sentHelloNames == ["Alex " + String(repeating: "\u{E9}", count: 61)])
        await store.disconnect(reason: "test finished")
    }

    @Test("A return to the foreground during the in-app sign-in starts the node again with a new sign-in request")
    func foregroundReturnRestartsTheInterruptedSignIn() async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let driver = RecordingTailnetNodeDriver(
            savedStatus: TailnetNodeStatus(
                backendState: .needsLogin,
                signInURL: signInURL,
                selfNode: nil,
                homeRelayRegion: nil,
                peers: []
            )
        )
        let store = try makeJoinStore(driver: driver, billing: nil, tailnetSettings: makeIsolatedTailnetSettings())
        await store.handleScenePhaseChange(.active)
        await store.signInToTailnet(deviceName: "iPhone 17 Pro")

        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)

        let calls = await driver.calls
        #expect(calls == [.start, .beginInteractiveLogin, .stop, .start, .beginInteractiveLogin])
    }

    @Test("A version 1 QR shows Update Vetro on this Mac and pairs nothing")
    func versionOneQRAsksForHostUpdate() async throws {
        let driver = try RecordingTailnetNodeDriver(savedStatus: signedInClientStatus())
        let transport = RecordingRouteTransport()
        let store = try makeJoinStore(
            driver: driver,
            billing: nil,
            tailnetSettings: makeIsolatedTailnetSettings(),
            transport: transport
        )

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

    private func waitUntilNodeRuns(in store: WorkspaceStore) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            if case .running = store.tailnetNodeState {
                return
            }
            try #require(ContinuousClock.now < deadline, "The Tailnet Node did not reach running")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func waitUntilStatusArrives(in store: WorkspaceStore) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while store.tailnetStatus == nil {
            try #require(ContinuousClock.now < deadline, "The Tailnet Node status did not arrive")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeJoinStore(
        driver: RecordingTailnetNodeDriver,
        billing: CountingStoreKitClient?,
        tailnetSettings: ClientTailnetSettings,
        transport: RecordingRouteTransport = RecordingRouteTransport()
    ) -> WorkspaceStore {
        makeJoinStore(
            driver: driver,
            billing: billing,
            tailnetSettings: tailnetSettings,
            transportFactory: { _ in transport }
        )
    }

    private func makeJoinStore(
        driver: RecordingTailnetNodeDriver,
        billing: CountingStoreKitClient?,
        tailnetSettings: ClientTailnetSettings,
        transportFactory: @escaping QRScannerAdapter.TransportFactory
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let entitlement = billing.map {
            StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: $0)
        } ?? StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: entitlement,
            faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: transportFactory,
            clientTailnet: makeTestClientTailnet(driver: driver),
            tailnetSettings: tailnetSettings,
            networkPathMonitor: nil
        )
    }
}
