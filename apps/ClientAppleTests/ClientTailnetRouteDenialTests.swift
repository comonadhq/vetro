import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Tailnet Route Denial")
struct ClientTailnetRouteDenialTests {
    @Test("A paired Host that denies a node of another user in the route test names both accounts, not a failed route")
    func pairedHostDenialOfAnotherUserNamesBothAccounts() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.20:54321", studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            stableNodeID: "nStudio1CNTRL",
            signerLoginName: "alex@example.com"
        )
        try await PairedHostStore(backend: keychain).saveHost(record)
        let store = try WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                throw .tailscalePeerDenied("remote Tailscale peer denied by host policy")
            },
            clientTailnet: makeTestClientTailnet(
                driver: RecordingTailnetNodeDriver(savedStatus: signedInClientStatus(loginName: "sam@example.com"))
            ),
            tailnetSettings: makeIsolatedTailnetSettings(hasStoredSignIn: true),
            networkPathMonitor: nil
        )
        await store.startDiscoveryAndLoad()
        let deadline = ContinuousClock.now + .seconds(5)
        while store.tailnetStatus == nil || store.tailnetReach(for: record) == .findingRoute,
              ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(store.tailnetReach(for: record) == .wrongAccount(TailnetAccountMismatch(
            nodeLoginName: "sam@example.com",
            nodeTailnet: "tail1a2b3.ts.net",
            hostSignerLoginName: "alex@example.com",
            hostTailnet: "tail1a2b3.ts.net"
        )))
    }
}
