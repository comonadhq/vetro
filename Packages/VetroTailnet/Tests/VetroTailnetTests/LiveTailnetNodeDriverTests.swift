import Foundation
import NetworkAdapters
@_spi(Testing) import TailnetLive
import Testing
import TransportCore

@Suite("Live tailnet node driver on a loopback test control", .serialized, .timeLimit(.minutes(3)))
struct LiveTailnetNodeDriverTests {
    private static let maxPings = 20

    @Test("Status gives each node its identity, key expiry and home relay region, and whois denies an unknown address")
    func statusMapsTheNodeIdentity() async throws {
        try await withTailnetPair { pair in
            let host = try await awaitStatus(of: pair.host) {
                $0.selfNode?.keyExpiry != nil && $0.homeRelayRegion != nil
            }
            let client = try await awaitStatus(of: pair.client) { $0.homeRelayRegion != nil }

            #expect(host.backendState == .running)
            #expect(host.signInURL == nil)
            #expect(host.homeRelayRegion == TestControl.homeRelayRegion)
            #expect(try host.selfNode == TailnetSelf(
                stableNodeID: TailnetStableNodeID(validating: "TESTCTRL00000001"),
                nodeName: TailnetNodeName(validating: TailnetPair.hostName),
                account: TailnetAccount(
                    loginName: "user-1@\(TestControl.tailnetName)",
                    tailnetName: TestControl.tailnetName,
                    magicDNSSuffix: TestControl.magicDNSSuffix
                ),
                addresses: ["100.64.0.1", "fd7a:115c:a1e0:ab12:4843:cd96:6240:1"],
                keyExpiry: TailnetPair.hostKeyExpiry
            ))
            #expect(client.homeRelayRegion == TestControl.homeRelayRegion)
            #expect(try client.selfNode == TailnetSelf(
                stableNodeID: TailnetStableNodeID(validating: "TESTCTRL00000002"),
                nodeName: TailnetNodeName(validating: TailnetPair.clientName),
                account: TailnetAccount(
                    loginName: "user-2@\(TestControl.tailnetName)",
                    tailnetName: TestControl.tailnetName,
                    magicDNSSuffix: TestControl.magicDNSSuffix
                ),
                addresses: ["100.64.0.2", "fd7a:115c:a1e0:ab12:4843:cd96:6240:2"],
                keyExpiry: nil
            ))
            await #expect(throws: NetworkAdapterError.tailscalePeerDenied("node: no such peer: 100.64.0.9")) {
                try await pair.host.whois(remoteAddress: "100.64.0.9")
            }
        }
    }

    @Test("A ping by stable node ID gives the next status a direct path to that peer")
    func pingByStableNodeIDGivesADirectPath() async throws {
        try await withTailnetPair { pair in
            let hostID = pair.hostSelf.stableNodeID
            var lastPeer: TailnetPeerStatus?
            for _ in 0 ..< Self.maxPings {
                let ping = try await pair.client.ping(hostID)
                lastPeer = try await pair.client.status().peers.first { $0.stableNodeID == hostID }
                let path = lastPeer.map { classifyPeerPath($0.pathInput) }
                guard case .reply = ping, path == .direct || path == .peerRelay else {
                    continue
                }
                #expect(path == .direct)
                #expect(lastPeer?.lastPing == ping)
                return
            }
            let lastPeerText = String(describing: lastPeer)
            Issue.record("after \(Self.maxPings) pings the Host peer has no direct or peer relay path: \(lastPeerText)")
        }
    }
}
