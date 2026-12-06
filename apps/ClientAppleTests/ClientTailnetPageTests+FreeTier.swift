import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

extension ClientTailnetPageTests {
    @Test("On Free one page open pings the included Host and 0 times an extra Host with a saved node ID")
    func freePageOpenPingsOnlyTheIncludedHost() async throws {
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
            Self.host("Mini", endpoint: "ts://mini-vetro.tail1a2b3.ts.net", id: mini, pairedAt: 2000)
        ] {
            try await hostStore.saveHost(host)
        }
        let clientTailnet = makeTestClientTailnet(driver: driver)
        let store = try Self.makeStore(
            keychain: keychain,
            clientTailnet: clientTailnet,
            settings: makeIsolatedTailnetSettings(),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: CountingStoreKitClient()
            )
        )
        await store.refreshEntitlement()
        await store.loadPairedHosts()
        try await clientTailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)

        await store.tailnetPageDidOpen()

        let pinged = await driver.calls.compactMap { call -> String? in
            guard case let .ping(node) = call else {
                return nil
            }
            return node.rawValue
        }
        #expect(store.entitlementSnapshot.tier == .free)
        #expect(pinged == ["nStudio1CNTRL"])
    }
}
