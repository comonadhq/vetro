import Testing
import TransportCore
@testable import VetroClient

@Suite("Tailnet Sign-In Sheet Progress Line")
struct TailnetSignInLineTests {
    @Test(
        "After the sign-in tap, a sign-in that stalls 15 s or fails names the reason and offers one next action",
        arguments: [
            (TailnetNodeState.signedOut(.notSignedIn), false, TailnetSignInLine.progress("Contacting Tailscale")),
            (.signedOut(.notSignedIn), true, .blocked(reason: "Tailscale did not answer. Check the network.")),
            (.failed(.controlUnreachable), false, .blocked(reason: "Tailscale did not answer. Check the network.")),
            (
                .failed(.stateUnreadable),
                false,
                .signInAgain(reason: "The tailnet state on this device does not open. Sign in again.")
            )
        ]
    )
    func stalledOrFailedSignInOffersRetry(
        state: TailnetNodeState,
        isStalled: Bool,
        expected: TailnetSignInLine
    ) {
        #expect(TailnetSignInLine(state: state, isStalled: isStalled, isBrowserClosed: false) == expected)
    }

    @Test(
        "A stopped node in the sign-in sheet offers the sign-in again and never says Contacting Tailscale",
        arguments: [false, true]
    )
    func stoppedNodeOffersSignInAgain(isStalled: Bool) {
        #expect(TailnetSignInLine(state: .stopped, isStalled: isStalled, isBrowserClosed: false) == .signIn)
    }
}
