import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Tailnet Node Name and Lost Sign-In")
@MainActor
struct HostTailnetNodeNameTests {
    private struct StoredSignInRow {
        let hasStoredSignIn: Bool
        let read: TailnetNodeState
        let expected: TailnetNodeState
    }

    @Test("A sign-in that the node needs while the Host holds a stored sign-in carries the expired reason")
    func storedSignInGivesTheExpiredReason() throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let rows = [
            StoredSignInRow(
                hasStoredSignIn: true,
                read: .awaitingLogin(signInURL, reason: .notSignedIn),
                expected: .awaitingLogin(signInURL, reason: .keyExpired)
            ),
            StoredSignInRow(hasStoredSignIn: true, read: .signedOut(.notSignedIn), expected: .signedOut(.keyExpired)),
            StoredSignInRow(
                hasStoredSignIn: false,
                read: .awaitingLogin(signInURL, reason: .notSignedIn),
                expected: .awaitingLogin(signInURL, reason: .notSignedIn)
            )
        ]

        for row in rows {
            let controller = try makeRemoteSetupHost(
                hostTailnet: nil,
                tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: row.hasStoredSignIn)
            )
            controller.applyTailnetNodeState(row.read)
            #expect(controller.remoteSetup.nodeState == row.expected, "\(row.read), stored \(row.hasStoredSignIn)")
        }
    }
}
