import Foundation
import Testing
@testable import VetroClient

@Suite("The Page of a Mac Says One Thing")
@MainActor
struct MacPageStateTests {
    @Test("Ready shows only when nothing says that the Mac is out of reach [control:mac-reach-state]", arguments: [
        (MacState.known(.awake, battery: nil), "Ready", true),
        (.known(.asleep, battery: nil), "Ready", true),
        (.checking, "Ready", true),
        (.missed(.needsSignIn), "Ready", true),
        (.missed(.outOfReach), "Signed in to Tailscale", false),
        (.missed(.noAnswer), "Signed in to Tailscale", false),
        (.missed(.noNetwork), "No Network", false)
    ])
    func readyFollowsTheState(state: MacState, title: String, isReady: Bool) throws {
        let row = try #require(MacReachRow(reach: .ready, state: state, hostName: "Studio Mac"))
        #expect(String(localized: row.title) == title)
        #expect(row.isReady == isReady)
        #expect((row.line != nil) == isReady)
        #expect(String(localized: row.routeWord) == (isReady ? "Ready" : "Saved"))
        #expect(MacReachRow(reach: .signIn, state: state, hostName: "Studio Mac") == nil)
    }
}
