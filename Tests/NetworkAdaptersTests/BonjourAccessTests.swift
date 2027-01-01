import Network
import Testing
@testable import NetworkAdapters

@Suite("The search for near Macs reports the permission of the network")
struct BonjourAccessTests {
    @Test("Only the policy error is a refusal [control:local-network-state]", arguments: [
        (NWBrowser.State.setup, nil),
        (.ready, true),
        (.waiting(.dns(-65570)), false),
        (.failed(.dns(-65570)), false),
        (.waiting(.dns(-65563)), nil),
        (.waiting(.posix(.ENETDOWN)), nil),
        (.cancelled, nil)
    ] as [(NWBrowser.State, Bool?)])
    func onlyThePolicyErrorIsARefusal(state: NWBrowser.State, isAllowed: Bool?) {
        #expect(BonjourDiscoveryBrowser.isAllowed(in: state) == isAllowed)
    }
}
