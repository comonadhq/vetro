import Testing
import TransportCore
@testable import VetroClient

extension ClientTierAndGroupsTests {
    @Test("On Free the earliest paired Host is included and each other Host is extra, on Personal each Host is open")
    func hostAllowanceFollowsTheEarliestPairedHost() {
        let earliest = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: "aa",
            endpoints: [],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let later = PairedHostRecord(
            hostName: "MacBook Pro",
            publicKeyHex: "bb",
            endpoints: [],
            pairedAtUnixSeconds: 2000,
            lastConnectedAtUnixSeconds: nil
        )
        let free = ClientEntitlementSnapshot(mode: .storeKitManaged, tier: .free, hasPendingPurchase: false)
        let lifetime = ClientEntitlementSnapshot(
            mode: .storeKitManaged,
            tier: .personalLifetime,
            hasPendingPurchase: false
        )
        let selfBuilt = ClientEntitlementSnapshot.initial(for: .selfBuilt)
        let hosts = [later, earliest]

        #expect(free.hostAllowance(forHostPublicKeyHex: "bb", in: []) == .free(.included))
        #expect(free.hostAllowance(forHostPublicKeyHex: "aa", in: hosts) == .free(.included))
        #expect(free.hostAllowance(forHostPublicKeyHex: "bb", in: hosts) == .free(.extra))
        #expect(free.hostAllowance(forHostPublicKeyHex: "cc", in: hosts) == .free(.extra))
        #expect(lifetime.hostAllowance(forHostPublicKeyHex: "bb", in: hosts) == .personal)
        #expect(selfBuilt.hostAllowance(forHostPublicKeyHex: "bb", in: hosts) == .selfBuilt)
    }
}
