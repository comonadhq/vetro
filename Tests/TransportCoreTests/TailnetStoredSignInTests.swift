import Foundation
import Testing
@testable import TransportCore

@Suite("A stored sign-in marks a signed-out or waiting node as expired")
struct TailnetStoredSignInTests {
    private static let signInURL = URL(string: "https://login.tailscale.com/a/4d5e6f") ?? URL(fileURLWithPath: "/")

    @Test("The expired reason shows only when a sign-in is stored", arguments: [
        (TailnetNodeState.signedOut(.notSignedIn), true, TailnetNodeState.signedOut(.keyExpired)),
        (.awaitingLogin(signInURL, reason: .notSignedIn), true, .awaitingLogin(signInURL, reason: .keyExpired)),
        (.stopped, true, .stopped),
        (.signedOut(.notSignedIn), false, .signedOut(.notSignedIn)),
        (.awaitingLogin(signInURL, reason: .notSignedIn), false, .awaitingLogin(signInURL, reason: .notSignedIn))
    ])
    func storedSignInGivesTheExpiredReason(
        state: TailnetNodeState,
        hasStoredSignIn: Bool,
        expected: TailnetNodeState
    ) {
        #expect(state.expiredWhenSignInIsStored(hasStoredSignIn) == expected)
    }
}
