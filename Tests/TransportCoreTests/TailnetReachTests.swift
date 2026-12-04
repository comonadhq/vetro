import Foundation
import Testing
@testable import TransportCore

@Suite("Tailnet Reach of One Paired Host")
struct TailnetReachTests {
    @Test("Each tier, switch, node, account, session and peer state gives one reach case")
    func reachCasePerClass() throws {
        for (input, expected) in try Self.rows() {
            #expect(reachHost(input) == expected, "\(input)")
        }
    }

    @Test("A stale Running status gives Finding a route until a fresh status shows the tested peer")
    func staleRunningWaitsForFreshStatus() throws {
        let stale = try Self.input(peer: TailnetHostPeerReport(isOnline: true, isFresh: false, routeTest: .passed))
        let fresh = try Self.input(peer: TailnetHostPeerReport(isOnline: true, isFresh: true, routeTest: .passed))
        #expect(reachHost(stale) == .findingRoute)
        #expect(reachHost(fresh) == .ready)
    }

    @Test("A node of another user names the node account and the Host signer account")
    func wrongAccountNamesSignerAccount() throws {
        let input = try Self.input(node: .running(Self.node(login: "sam@example.com")))
        let expected = TailnetAccountMismatch(
            nodeLoginName: "sam@example.com",
            nodeTailnet: Self.tailnet,
            hostSignerLoginName: "alex@example.com",
            hostTailnet: Self.tailnet
        )
        #expect(reachHost(input) == .wrongAccount(expected))
    }

    @Test("The Remote access switch off gives Turn On on Personal even while the last node state says Running")
    func switchOffGivesTurnOn() throws {
        #expect(try reachHost(Self.input(isRemoteAccessOn: false)) == .turnOn)
    }

    private static let tailnet = "tail1a2b3.ts.net"

    private static func node(login: String = "alex@example.com", tailnet: String = tailnet) throws -> TailnetSelf {
        try TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "nPhone1CNTRL"),
            nodeName: TailnetNodeName(validating: "iphone-17-pro-vetro"),
            account: TailnetAccount(loginName: login, tailnetName: login, magicDNSSuffix: tailnet),
            addresses: ["100.80.12.20"],
            keyExpiry: nil
        )
    }

    private static func input(
        tier: TailnetClientTier = .personal,
        isRemoteAccessOn: Bool = true,
        node: TailnetNodeState? = nil,
        signer: String? = "alex@example.com",
        hasRoute: Bool = true,
        session: TailnetSessionRoute = .none,
        peer: TailnetHostPeerReport? = TailnetHostPeerReport(isOnline: true, isFresh: true, routeTest: .passed)
    ) throws -> TailnetReachInput {
        let route = try TailnetRoute.parse("ts://studio-vetro.\(tailnet)")
        return try TailnetReachInput(
            tier: tier,
            isRemoteAccessOn: isRemoteAccessOn,
            node: node ?? .running(Self.node()),
            hostSignerLoginName: signer,
            hostRoute: hasRoute ? route : nil,
            session: session,
            hostPeer: peer
        )
    }

    private static func rows() throws -> [(TailnetReachInput, TailnetReach)] {
        let url = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let untested = TailnetHostPeerReport(isOnline: true, isFresh: true, routeTest: .untested)
        let offline = TailnetHostPeerReport(isOnline: false, isFresh: true, routeTest: .passed)
        let routeFailed = TailnetHostPeerReport(
            isOnline: true,
            isFresh: true,
            routeTest: .failed(reason: "Connection timed out.")
        )
        let otherTailnet = try node(tailnet: "tail9z9z9.ts.net")
        return try [
            (input(tier: .free, hasRoute: false), .lanOnly),
            (input(tier: .free, isRemoteAccessOn: false), .upgrade),
            (input(isRemoteAccessOn: false, node: .stopped), .turnOn),
            (input(node: .stopped), .signIn),
            (input(node: .signedOut(.keyExpired)), .signIn),
            (input(node: .awaitingLogin(url)), .finishSignIn(url)),
            (input(node: .awaitingApproval), .awaitingApproval),
            (input(node: .starting), .contactingTailscale),
            (input(node: .failed(.controlUnreachable)), .failed(.node(.controlUnreachable))),
            (
                input(node: .running(otherTailnet), signer: nil),
                .wrongAccount(
                    TailnetAccountMismatch(
                        nodeLoginName: "alex@example.com",
                        nodeTailnet: "tail9z9z9.ts.net",
                        hostSignerLoginName: nil,
                        hostTailnet: tailnet
                    )
                )
            ),
            (input(node: .running(node(login: "sam@example.com")), session: .tailnet), .connected),
            (input(session: .otherRoute), .ready),
            (input(peer: nil), .findingRoute),
            (input(peer: untested), .findingRoute),
            (input(peer: offline), .offline),
            (input(peer: routeFailed), .failed(.route(reason: "Connection timed out.")))
        ]
    }
}
