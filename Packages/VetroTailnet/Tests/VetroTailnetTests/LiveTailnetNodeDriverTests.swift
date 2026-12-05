import Foundation
import NetworkAdapters
@_spi(Testing) import TailnetLive
import Testing
import TransportCore

@Suite("Live tailnet node driver on a loopback test control", .serialized, .timeLimit(.minutes(3)))
struct LiveTailnetNodeDriverTests {
    private static let maxPings = 20
    private static let maxDatagramAttempts = 20

    @Test("Status gives each node its account, tailnet, addresses, key expiry or none, and home relay region")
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

    @Test("A packet path carries a datagram to the Host relay and back, and the Host names the Client as its source")
    func packetPathCarriesADatagramThroughTheHostRelay() async throws {
        try await withTailnetPair { pair in
            let hostApp = try LoopbackDatagramSocket()
            let clientApp = try LoopbackDatagramSocket()
            try await pair.host.startRelay(tailnetPort: TailnetRoute.vetroPort, loopbackPort: hostApp.port)
            let pathPort = try await pair.client.openPacketPath(to: pair.hostSelf.stableNodeID)
            let frame = Array("vetro-frame".utf8)

            for _ in 0 ..< Self.maxDatagramAttempts {
                clientApp.send(frame, toPort: pathPort)
                guard let atHost = hostApp.receive() else {
                    continue
                }
                hostApp.send(atHost.bytes, toPort: atHost.sourcePort)
                guard let atClient = clientApp.receive() else {
                    continue
                }
                #expect(atHost.bytes == frame)
                #expect(atClient.bytes == frame)
                #expect(pair.host.tailnetSource(ofLoopbackPort: atHost.sourcePort)?.address == "100.64.0.2")
                return
            }
            Issue.record("no datagram made the round trip after \(Self.maxDatagramAttempts) sends")
        }
    }

    @Test("Whois of the Client tailnet address on the Host gives the Client stable node ID and login name")
    func whoisOfTheClientAddressGivesTheClientIdentity() async throws {
        try await withTailnetPair { pair in
            let identity = try await pair.host.whois(remoteAddress: "100.64.0.2")

            #expect(identity == TailscalePeerIdentity(
                nodeID: "TESTCTRL00000002",
                loginName: "user-2@\(TestControl.tailnetName)",
                isOnline: true
            ))
        }
    }

    @Test("Whois of an address that no node owns gives a peer denial")
    func whoisOfAnUnknownAddressGivesAPeerDenial() async throws {
        try await withTailnetPair { pair in
            await #expect(throws: NetworkAdapterError.tailscalePeerDenied("node: no such peer: 100.64.0.9")) {
                try await pair.host.whois(remoteAddress: "100.64.0.9")
            }
        }
    }
}
