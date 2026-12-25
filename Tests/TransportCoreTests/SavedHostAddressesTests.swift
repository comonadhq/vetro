import CoreProtocol
import Testing
@testable import TransportCore

@Suite("Addresses that a Client learns in a Session")
struct SavedHostAddressesTests {
    private static let home = "lan://192.168.1.20:47800"
    private static let office = "lan://10.0.0.7:47800"
    private static let hotel = "lan://172.16.0.9:47800"
    private static let airport = "lan://10.8.0.3:47800"
    private static let foundName = "lan://studio.local:47800"
    private static let node = "ts://studio.tail1234.ts.net"
    private static let renamedNode = "ts://studio-2.tail1234.ts.net"
    private static let tunnel = "cf://mac.example.com"
    private static let otherTunnel = "cf://desk.example.com"
    private static let quickTunnel = "cfq://red-blue.trycloudflare.com"

    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let saved: [String]
        let listed: [String]
        var paused: HostAddressKinds = []
        var session: String? = home
        var typed: String?
        let wanted: [String]
    }

    static let cases = [
        Case(
            testDescription: "a new address",
            saved: [home],
            listed: [home, node, tunnel],
            wanted: [home, node, tunnel]
        ),
        Case(
            testDescription: "an address that the owner turned off",
            saved: [home, node],
            listed: [home],
            wanted: [home]
        ),
        Case(
            testDescription: "a changed tunnel",
            saved: [home, tunnel],
            listed: [home, otherTunnel],
            wanted: [home, otherTunnel]
        ),
        Case(
            testDescription: "a Mac in another network",
            saved: [home, node],
            listed: [office, node],
            session: foundName,
            wanted: [office, home, node]
        ),
        Case(
            testDescription: "a Mac that is home again",
            saved: [office, home, node],
            listed: [home, node],
            session: foundName,
            wanted: [home, office, node]
        ),
        Case(
            testDescription: "a new port of the Mac",
            saved: [home, office],
            listed: ["lan://192.168.1.20:50123"],
            session: foundName,
            wanted: ["lan://192.168.1.20:50123", office]
        ),
        Case(
            testDescription: "one network too many",
            saved: [hotel, office, home],
            listed: [airport],
            session: foundName,
            wanted: [airport, hotel, office]
        ),
        Case(
            testDescription: "a Session outside the local network",
            saved: [home, node],
            listed: [office, node, tunnel],
            session: node,
            wanted: [home, node, tunnel]
        ),
        Case(
            testDescription: "a Session outside and a Mac with no local network",
            saved: [home, office, tunnel],
            listed: [tunnel],
            session: tunnel,
            wanted: [home, office, tunnel]
        ),
        Case(
            testDescription: "Tailscale has no connection",
            saved: [home, node],
            listed: [home],
            paused: .tailscale,
            wanted: [home, node]
        ),
        Case(
            testDescription: "the tunnel has no connection",
            saved: [home, tunnel],
            listed: [home],
            paused: .tunnel,
            wanted: [home, tunnel]
        ),
        Case(
            testDescription: "the Mac has no local network",
            saved: [home, node],
            listed: [node],
            paused: .localNetwork,
            session: foundName,
            wanted: [home, node]
        ),
        Case(
            testDescription: "the Mac has no local network and the phone knows three",
            saved: [home, office, hotel, node],
            listed: [node],
            paused: .localNetwork,
            session: foundName,
            wanted: [home, office, hotel, node]
        ),
        Case(
            testDescription: "another kind is paused",
            saved: [home, node, tunnel],
            listed: [home],
            paused: .tunnel,
            wanted: [home, tunnel]
        ),
        Case(
            testDescription: "a temporary tunnel never pauses",
            saved: [home, quickTunnel],
            listed: [home],
            paused: .all,
            wanted: [home]
        ),
        Case(
            testDescription: "the address of the Session",
            saved: [node, tunnel],
            listed: [node],
            session: tunnel,
            wanted: [node, tunnel]
        ),
        Case(
            testDescription: "a typed address",
            saved: [home, tunnel],
            listed: [home],
            typed: tunnel,
            wanted: [home, tunnel]
        ),
        Case(
            testDescription: "a typed address of an earlier network",
            saved: [home, office, hotel, node],
            listed: [airport, node],
            session: foundName,
            typed: home,
            wanted: [airport, home, office, node]
        ),
        Case(
            testDescription: "a typed address with a port of its own",
            saved: [home, node],
            listed: ["lan://192.168.1.20:50123", node],
            session: foundName,
            typed: home,
            wanted: ["lan://192.168.1.20:50123", home, node]
        ),
        Case(
            testDescription: "a Session over the oldest address",
            saved: [office, hotel, home],
            listed: [airport],
            session: home,
            wanted: [home, airport, office]
        ),
        Case(
            testDescription: "a typed address of a temporary tunnel",
            saved: [home, quickTunnel],
            listed: [home],
            typed: quickTunnel,
            wanted: [home]
        ),
        Case(testDescription: "the last address", saved: [node], listed: [], session: foundName, wanted: [node])
    ]

    @Test("Only the owner removes an address, and never the last one [control:new-address-rule]", arguments: cases)
    func ownerDecides(example: Case) throws {
        let saved = try SavedHostAddresses(routes: example.saved.map(TransportRoute.parse), tailscaleNode: nil)
        let list = try HostAddressList(addresses: example.listed, pausedKinds: example.paused, tailscaleNode: nil)
        let session = try example.session.map(TransportRoute.parse)
        let typed = try example.typed.map(TransportRoute.parse)
        let next = try saved.updated(with: list, sessionRoute: session, typedRoute: typed)
        #expect(next.routes.map(\.canonicalString) == example.wanted)
        #expect(try next.updated(with: list, sessionRoute: session, typedRoute: typed) == next)
    }

    @Test("The same list two times gives one record, and an address in use stays [control:new-address-law]")
    func sameListTwoTimes() throws {
        let all = try [Self.home, Self.office, Self.hotel, Self.node, Self.tunnel].map(TransportRoute.parse)
        let orders = all.flatMap { first in all.flatMap { second in all.map { [first, second, $0] } } }
        let sessions = try all + [.parse(Self.foundName)]
        let lists = try [[Self.airport, Self.node], [Self.home], ["lan://10.0.0.7:50123", Self.otherTunnel], []].map {
            try HostAddressList(addresses: $0, pausedKinds: [], tailscaleNode: nil)
        }
        var wrong: [String] = []
        for order in orders where Set(order).count == 3 {
            let routes = order.sorted { $0.priorityRank < $1.priorityRank }
            let saved = SavedHostAddresses(routes: routes, tailscaleNode: nil)
            for (session, list) in sessions.flatMap({ session in lists.map { (session, $0) } }) {
                let next = try saved.updated(with: list, sessionRoute: session, typedRoute: order[0])
                let again = try next.updated(with: list, sessionRoute: session, typedRoute: order[0])
                let inUse = order.filter { $0 == session || $0 == order[0] }
                let local = next.routes.filter(\.isLocalNetwork)
                let teachesLocal = session.isLocalNetwork && list.addresses.contains { $0.hasPrefix("lan:") }
                let isAllowed = teachesLocal || local == routes.filter(\.isLocalNetwork)
                if again != next || !inUse.allSatisfy(next.routes.contains) || !isAllowed {
                    wrong.append("\(order) \(session) \(list.addresses)")
                }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.prefix(3))")
    }

    @Test(
        "One wrong address refuses the whole list [control:new-address-strict]",
        arguments: [
            "lan://192.168.1.21", "lan://a@192.168.1.21:47800", "ts://100.64.0.1", "ts://studio.example.com",
            "cfq://mac.example.com", "cf://mac.example.com:8443", "https://mac.example.com", "192.168.1.21:47800", " "
        ]
    )
    func wrongAddressRefusesTheList(wrong: String) throws {
        let saved = try SavedHostAddresses(routes: [.parse(Self.home)], tailscaleNode: nil)
        let list = try HostAddressList(addresses: [Self.office, wrong], pausedKinds: [], tailscaleNode: nil)
        #expect(throws: TransportError.self) { _ = try saved.updated(with: list, sessionRoute: nil, typedRoute: nil) }
    }

    @Test("A Tailscale address keeps the node that belongs to it [control:new-address-node]")
    func nodeBelongsToItsAddress() throws {
        let first = try HostTailscaleNode(stableNodeID: "nFirst", signerLoginName: "owner@example.com")
        let second = try HostTailscaleNode(stableNodeID: "nSecond", signerLoginName: "owner@example.com")
        let saved = try SavedHostAddresses(routes: [.parse(Self.home), .parse(Self.node)], tailscaleNode: first)
        let home = Self.home
        let cases: [(HostAddressList, HostTailscaleNode?)] = try [
            (HostAddressList(addresses: [home, Self.node], pausedKinds: [], tailscaleNode: second), second),
            (HostAddressList(addresses: [home, Self.node], pausedKinds: [], tailscaleNode: nil), first),
            (HostAddressList(addresses: [home, Self.renamedNode], pausedKinds: [], tailscaleNode: nil), nil),
            (HostAddressList(addresses: [home], pausedKinds: .tailscale, tailscaleNode: nil), first),
            (HostAddressList(addresses: [home], pausedKinds: [], tailscaleNode: nil), nil)
        ]
        for (list, wanted) in cases {
            #expect(try saved.updated(with: list, sessionRoute: nil, typedRoute: nil).tailscaleNode == wanted)
        }
        let wrongNode = try HostTailscaleNode(stableNodeID: "n_1", signerLoginName: "owner@example.com")
        let list = try HostAddressList(addresses: [Self.node], pausedKinds: [], tailscaleNode: wrongNode)
        #expect(throws: TransportError.self) { _ = try saved.updated(with: list, sessionRoute: nil, typedRoute: nil) }
    }

    @Test("A full record keeps the address of the Session and the listed addresses [control:new-address-limit]")
    func fullRecordKeepsTheBestAddresses() throws {
        let old = (1 ... HostAddressList.maxAddresses).map { "cf://old-\($0).example.com" }
        let saved = try SavedHostAddresses(routes: old.map(TransportRoute.parse), tailscaleNode: nil)
        let list = try HostAddressList(addresses: [Self.home, Self.node], pausedKinds: .tunnel, tailscaleNode: nil)
        let next = try saved.updated(with: list, sessionRoute: .parse(Self.foundName), typedRoute: .parse(old[7]))
        #expect(next.routes.map(\.canonicalString) == [Self.home, Self.node, old[7]] + old.prefix(5))

        let networks = try (1 ... 7).map { try TransportRoute.parse("lan://10.0.\($0).7:47800") }
        let away = try SavedHostAddresses(routes: networks + [.parse(Self.otherTunnel)], tailscaleNode: nil)
            .updated(with: list, sessionRoute: .parse(Self.otherTunnel), typedRoute: nil)
        #expect(try away.routes == networks + [.parse(Self.otherTunnel)])
    }

    @Test("The first screen asks one local address before the remote ones [control:new-address-dial-order]")
    func dialOrder() throws {
        let routes = try [Self.office, Self.home, Self.node, Self.tunnel].map(TransportRoute.parse)
        let wanted = [Self.office, Self.node, Self.tunnel, Self.home]
        #expect(routes.inDialOrder.map(\.canonicalString) == wanted)
    }
}
