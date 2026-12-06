import Foundation
import Testing
@testable import TransportCore

@Suite("Tailnet Reach of One Paired Host")
struct TailnetReachTests {
    @Test("Each Host allowance, switch, node, account, session and peer state gives one reach case")
    func reachCasePerClass() throws {
        for (input, expected) in try Self.rows() {
            #expect(reachHost(input) == expected, "\(input)")
        }
    }

    @Test("An expired key gives Renew, and a node that never signed in gives Sign in [control:renew-expired-key]")
    func expiredKeyGivesRenew() throws {
        let url = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        #expect(try reachHost(Self.input(node: .signedOut(.keyExpired))) == .renew)
        #expect(try reachHost(Self.input(node: .awaitingLogin(url, reason: .keyExpired))) == .renew)
        #expect(try reachHost(Self.input(node: .signedOut(.notSignedIn))) == .signIn)
        #expect(try reachHost(Self.input(node: .awaitingLogin(url, reason: .notSignedIn))) == .finishSignIn(url))
    }

    @Test("A stale Running status gives Finding a route until a fresh status shows the tested peer")
    func staleRunningWaitsForFreshStatus() throws {
        let stale = try Self.input(peer: TailnetHostPeerReport(isOnline: true, isFresh: false, routeTest: .passed))
        let fresh = try Self.input(peer: TailnetHostPeerReport(isOnline: true, isFresh: true, routeTest: .passed))
        #expect(reachHost(stale) == .findingRoute)
        #expect(reachHost(fresh) == .ready)
    }

    @Test("A node of another user that has no fresh status of the Host node names both accounts")
    func wrongAccountNamesSignerAccount() throws {
        let otherUser = try TailnetNodeState.running(Self.node(login: "sam@example.com"))
        let stale = TailnetHostPeerReport(isOnline: true, isFresh: false, routeTest: .passed)
        let expected = TailnetAccountMismatch(
            nodeLoginName: "sam@example.com",
            nodeTailnet: Self.tailnet,
            hostSignerLoginName: "alex@example.com",
            hostTailnet: Self.tailnet
        )
        #expect(try reachHost(Self.input(node: otherUser, peer: nil)) == .wrongAccount(expected))
        #expect(try reachHost(Self.input(node: otherUser, peer: stale)) == .wrongAccount(expected))
    }

    @Test("A node of another user that sees the Host node lets the route test decide")
    func visibleHostOfAnotherAccountUsesTheRouteTest() throws {
        let otherUser = try TailnetNodeState.running(Self.node(login: "sam@example.com"))
        let timedOut = TailnetHostPeerReport(
            isOnline: true,
            isFresh: true,
            routeTest: .failed(reason: "Connection timed out.")
        )
        let untested = TailnetHostPeerReport(isOnline: true, isFresh: true, routeTest: .untested)
        let passed = TailnetHostPeerReport(isOnline: true, isFresh: true, routeTest: .passed)
        #expect(try reachHost(Self.input(node: otherUser, peer: untested)) == .findingRoute)
        #expect(try reachHost(Self.input(node: otherUser, peer: passed)) == .ready)
        #expect(
            try reachHost(Self.input(node: otherUser, peer: timedOut))
                == .failed(.route(reason: "Connection timed out."))
        )
    }

    @Test("A Host denial names both accounts for a node of another user and gives its reason for the signer node")
    func hostDenialNamesBothAccountsOnlyWhenTheAccountDiffers() throws {
        let denied = TailnetHostPeerReport(
            isOnline: true,
            isFresh: true,
            routeTest: .deniedByHost(reason: "Studio Mac does not allow this device on its tailnet.")
        )
        let otherUser = try TailnetNodeState.running(Self.node(login: "sam@example.com"))
        let expected = TailnetAccountMismatch(
            nodeLoginName: "sam@example.com",
            nodeTailnet: Self.tailnet,
            hostSignerLoginName: "alex@example.com",
            hostTailnet: Self.tailnet
        )
        #expect(try reachHost(Self.input(node: otherUser, peer: denied)) == .wrongAccount(expected))
        #expect(
            try reachHost(Self.input(peer: denied))
                == .failed(.route(reason: "Studio Mac does not allow this device on its tailnet."))
        )
    }

    @Test("The Remote access switch off gives Turn On on Personal even while the last node state says Running")
    func switchOffGivesTurnOn() throws {
        #expect(try reachHost(Self.input(isRemoteAccessOn: false)) == .turnOn)
    }

    @Test("On Free the included Host follows its node and peer state, and an extra Host gives Upgrade with its denial")
    func freeReachesOnlyTheIncludedHost() throws {
        #expect(try reachHost(Self.input(allowance: .free(.included))) == .ready)
        #expect(try reachHost(Self.input(allowance: .free(.included), node: .stopped)) == .signIn)
        #expect(try reachHost(Self.input(allowance: .free(.extra))) == .upgrade(.extraHost))
        #expect(try reachHost(Self.input(allowance: .free(.extra), session: .tailnet)) == .upgrade(.extraHost))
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
        allowance: HostAllowance = .personal,
        isRemoteAccessOn: Bool = true,
        node: TailnetNodeState? = nil,
        signer: String? = "alex@example.com",
        hasRoute: Bool = true,
        session: TailnetSessionRoute = .none,
        peer: TailnetHostPeerReport? = TailnetHostPeerReport(isOnline: true, isFresh: true, routeTest: .passed)
    ) throws -> TailnetReachInput {
        let route = try TailnetRoute.parse("ts://studio-vetro.\(tailnet)")
        return try TailnetReachInput(
            allowance: allowance,
            isRemoteAccessOn: isRemoteAccessOn,
            node: node ?? .running(Self.node()),
            hostSignerLoginName: signer,
            hostRoute: hasRoute ? route : nil,
            session: session,
            hostPeer: peer
        )
    }

    private static func rows() throws -> [(TailnetReachInput, TailnetReach)] {
        let untested = TailnetHostPeerReport(isOnline: true, isFresh: true, routeTest: .untested)
        let offline = TailnetHostPeerReport(isOnline: false, isFresh: true, routeTest: .passed)
        let routeFailed = TailnetHostPeerReport(
            isOnline: true,
            isFresh: true,
            routeTest: .failed(reason: "Connection timed out.")
        )
        let otherTailnet = try node(tailnet: "tail9z9z9.ts.net")
        return try [
            (input(allowance: .free(.extra), hasRoute: false), .lanOnly),
            (input(allowance: .free(.extra), isRemoteAccessOn: false), .upgrade(.extraHost)),
            (input(isRemoteAccessOn: false, node: .stopped), .turnOn),
            (input(node: .stopped), .signIn),
            (input(node: .awaitingApproval), .awaitingApproval),
            (input(node: .starting), .contactingTailscale),
            (input(node: .failed(.controlUnreachable)), .failed(.node(.controlUnreachable))),
            (
                input(node: .running(otherTailnet), signer: nil, peer: nil),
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
