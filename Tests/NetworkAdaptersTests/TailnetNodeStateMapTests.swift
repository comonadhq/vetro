import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet Node Status Reads to Node States")
struct TailnetNodeStateMapTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Each status read maps to exactly one node state", arguments: try statusReadRows())
    func statusReadMapsToOneNodeState(
        read: Result<TailnetNodeStatus, TailnetDriverError>,
        expected: TailnetNodeState
    ) {
        #expect(tailnetNodeState(from: read, now: Self.now) == expected)
    }

    private static func statusReadRows() throws -> [(Result<TailnetNodeStatus, TailnetDriverError>, TailnetNodeState)] {
        guard let signInURL = URL(string: "https://login.tailscale.com/a/1a2b3c") else {
            throw URLError(.badURL)
        }
        let node = try hostNode(keyExpiry: nil)
        let expiredNode = try hostNode(keyExpiry: now)
        let validNode = try hostNode(keyExpiry: now.addingTimeInterval(1))
        return [
            (.failure(.notStarted), .stopped),
            (.success(status(.stopped)), .stopped),
            (.success(status(.starting)), .starting),
            (.success(status(.needsLogin, signInURL: signInURL)), .awaitingLogin(signInURL, reason: .notSignedIn)),
            (
                .success(status(.needsLogin, signInURL: signInURL, selfNode: expiredNode)),
                .awaitingLogin(signInURL, reason: .keyExpired)
            ),
            (.success(status(.needsLogin)), .signedOut(.notSignedIn)),
            (.success(status(.needsLogin, selfNode: validNode)), .signedOut(.notSignedIn)),
            (.success(status(.needsLogin, selfNode: expiredNode)), .signedOut(.keyExpired)),
            (.success(status(.needsMachineAuth)), .awaitingApproval),
            (.success(status(.running, selfNode: node)), .running(node)),
            (.success(status(.running)), .starting),
            (.failure(.stateUnreadable), .failed(.stateUnreadable)),
            (.failure(.relayFailed("tailnet port in use")), .stopped),
            (.failure(.library(code: 7, message: "the node failed")), .failed(.library(code: 7)))
        ]
    }

    private static func status(
        _ backendState: TailnetBackendState,
        signInURL: URL? = nil,
        selfNode: TailnetSelf? = nil
    ) -> TailnetNodeStatus {
        TailnetNodeStatus(
            backendState: backendState,
            signInURL: signInURL,
            selfNode: selfNode,
            homeRelayRegion: nil,
            peers: []
        )
    }

    private static func hostNode(keyExpiry: Date?) throws -> TailnetSelf {
        try TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "HOSTNODE1"),
            nodeName: .vetroNode(deviceName: "MacBook Pro"),
            account: TailnetAccount(
                loginName: "owner@example.com",
                tailnetName: "example.com",
                magicDNSSuffix: "tail1a2b.ts.net"
            ),
            addresses: ["100.64.0.1"],
            keyExpiry: keyExpiry
        )
    }
}
