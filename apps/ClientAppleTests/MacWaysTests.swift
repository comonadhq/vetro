import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

private let home = "lan://192.168.1.24:47800"
private let office = "lan://10.0.0.7:47800"
private let node = "ts://studio.tail1a2b3.ts.net"
private let tunnel = "cf://studio.example.com"
private let otherTunnel = "cf://office.example.com"

private func at(_ address: String, _ status: RouteDiagnosticStatus? = nil) throws -> WayAddress {
    try WayAddress(route: .parse(address), status: status)
}

private func facts(
    _ addresses: [WayAddress],
    reach: TailnetReach = .lanOnly,
    check: WaysCheck = .ended,
    change: (inout MacWaysFacts) -> Void = { _ in }
) -> MacWaysFacts {
    var facts = MacWaysFacts(hostName: "Studio Mac", addresses: addresses, reach: reach, check: check)
    change(&facts)
    return facts
}

@Suite("The ways to a Mac")
struct MacWaysTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let way: MacWay
        let facts: MacWaysFacts
        let state: WayState?
        let word: String?
        let line: String
        var step: WayStep?
    }

    @Test("Each finding gives one state, one word, one line and one step [control:mac-ways-table]", arguments: try [
        Row(
            testDescription: "no web address",
            way: .cloudflare,
            facts: facts([at(home)]),
            state: .notSetUp,
            word: "Not Set Up",
            line: "From anywhere, on your own web address"
        ),
        Row(
            testDescription: "no Tailscale address",
            way: .tailscale,
            facts: facts([at(home)]),
            state: .notSetUp,
            word: "Not Set Up",
            line: "From anywhere, with your own account",
            step: .setUp
        ),
        Row(
            testDescription: "no Tailscale address, but an own web address",
            way: .tailscale,
            facts: facts([at(home), at(tunnel)]),
            state: .notSetUp,
            word: "Not Set Up",
            line: "From anywhere, with your own account"
        ),
        Row(
            testDescription: "in use",
            way: .tailscale,
            facts: facts([at(home), at(node)], reach: .connected) { $0.inUse = .tailscale },
            state: .works,
            word: "Connected",
            line: "Connected with Tailscale"
        ),
        Row(
            testDescription: "an answer",
            way: .wifi,
            facts: facts([at(home, .reachable(latencyMs: 8))]),
            state: .works,
            word: "Answers · 8 ms",
            line: "At home, on the same Wi-Fi or cable network"
        ),
        Row(
            testDescription: "an answer at a new address",
            way: .wifi,
            facts: facts([at(home, .unreachable(.timedOut))]) { $0.nearby = .reachable(latencyMs: 4) },
            state: .works,
            word: "Answers · 4 ms",
            line: "At home, on the same Wi-Fi or cable network"
        ),
        Row(
            testDescription: "the check runs",
            way: .wifi,
            facts: facts([at(home)], check: .running),
            state: .looking,
            word: nil,
            line: "At home, on the same Wi-Fi or cable network"
        ),
        Row(
            testDescription: "nobody asked",
            way: .tailscale,
            facts: facts([at(home), at(node)], reach: .findingRoute, check: .notYet),
            state: nil,
            word: nil,
            line: "From anywhere, with your own account"
        ),
        Row(
            testDescription: "silence at another network",
            way: .wifi,
            facts: facts([at(home, .unreachable(.timedOut))]) { $0.network = .wifi },
            state: .broken,
            word: "No Answer",
            line: "No answer. It sleeps, or this is not its Wi-Fi."
        ),
        Row(
            testDescription: "silence on cellular",
            way: .wifi,
            facts: facts([at(home, .unreachable(.timedOut))]) { $0.network = .cellular },
            state: .broken,
            word: "No Answer",
            line: "Away from its Wi-Fi"
        ),
        Row(
            testDescription: "the Mac does not know this device",
            way: .wifi,
            facts: facts([at(home, .authFailed(.hostRejectedClientKey))]),
            state: .broken,
            word: "No Access",
            line: "The Mac does not know this device. Pair it again."
        ),
        Row(
            testDescription: "Cloudflare asks for a sign-in",
            way: .cloudflare,
            facts: facts([at(tunnel, .authFailed(.cloudflareAccessSignInRequired))]),
            state: .broken,
            word: "No Access",
            line: "Sign in to Cloudflare to see it.",
            step: .cloudflare(hostname: "studio.example.com")
        ),
        Row(
            testDescription: "a tunnel that answers keeps its sign-in",
            way: .cloudflare,
            facts: facts([at(tunnel, .reachable(latencyMs: 41))]),
            state: .works,
            word: "Answers · 41 ms",
            line: "From anywhere, on your own web address",
            step: .cloudflare(hostname: "studio.example.com")
        )
    ])
    func eachFindingGivesOneRow(row: Row) throws {
        try expect(row)
    }

    private func expect(_ row: Row) throws {
        let ways = MacWays(row.facts)
        let shown = try #require(ways.rows.first { $0.way == row.way })
        #expect(ways.rows.map(\.way) == [.wifi, .tailscale, .cloudflare])
        #expect(shown.state == row.state)
        #expect(shown.word.map { String(localized: $0) } == row.word)
        #expect(String(localized: shown.line) == row.line)
        #expect(shown.step == row.step)
    }
}

extension MacWaysTests {
    @Test("Tailscale names its own step, and Check Again replaces Retry [control:mac-ways-tailscale]", arguments: try [
        Row(
            testDescription: "signed out",
            way: .tailscale,
            facts: facts([at(node, .unreachable(.tailnetNodeNotRunning))], reach: .signIn),
            state: .broken,
            word: nil,
            line: "Sign in to Tailscale to reach Studio Mac from here.",
            step: .tailscale(.signIn)
        ),
        Row(
            testDescription: "turned off",
            way: .tailscale,
            facts: facts([at(node)], reach: .turnOn, check: .running),
            state: .broken,
            word: nil,
            line: "Tailscale is off on this device.",
            step: .tailscale(.turnOn)
        ),
        Row(
            testDescription: "offline",
            way: .tailscale,
            facts: facts([at(node, .unreachable(.timedOut))], reach: .offline),
            state: .broken,
            word: nil,
            line: "Studio Mac is offline in Tailscale. Make sure that it is awake."
        ),
        Row(
            testDescription: "starting",
            way: .tailscale,
            facts: facts([at(node, .unreachable(.tailnetNodeNotRunning))], reach: .contactingTailscale),
            state: .looking,
            word: nil,
            line: "From anywhere, with your own account"
        ),
        Row(
            testDescription: "starting for too long",
            way: .tailscale,
            facts: facts([at(node)], reach: .contactingTailscale) { $0.isStalled = true },
            state: .broken,
            word: nil,
            line: "Tailscale did not answer. Check the network."
        ),
        Row(
            testDescription: "the check decides after an old status",
            way: .tailscale,
            facts: facts([at(node, .unreachable(.differentAppVersion))], reach: .findingRoute),
            state: .broken,
            word: "Needs Update",
            line: "The two Vetro apps do not match. Update Vetro on this device and on the Mac."
        )
    ])
    func tailscaleNamesItsStep(row: Row) throws {
        try expect(row)
    }

    @Test("An answer over Tailscale wins over each step of Tailscale [control:mac-ways-answer-wins]")
    func answerWinsOverEachStep() throws {
        let reaches: [TailnetReach] = [
            .turnOn, .signIn, .renew, .awaitingApproval, .contactingTailscale, .findingRoute, .offline,
            .failed(.node(.library(code: 1))), .failed(.route(reason: "old")), .ready
        ]
        for reach in reaches {
            let row = try MacWayRow(.tailscale, in: facts([at(node, .reachable(latencyMs: 64))], reach: reach))
            #expect(row.state == .works, "\(reach)")
            #expect(row.step == nil, "\(reach)")
            #expect(row.routeToUse?.canonicalString == node, "\(reach)")
        }
    }

    @Test("Several addresses give one row with the fastest answer [control:mac-ways-several]")
    func severalAddressesGiveOneRow() throws {
        let ways = try MacWays(facts([
            at(home, .unreachable(.timedOut)),
            at(office, .reachable(latencyMs: 12)),
            at(tunnel, .reachable(latencyMs: 40)),
            at(otherTunnel, .authFailed(.cloudflareAccessSignInRequired))
        ]))
        let (wifi, cloudflare) = (ways.rows[0], ways.rows[2])
        #expect(ways.rows.map(\.way) == [.wifi, .tailscale, .cloudflare])
        #expect(wifi.word.map { String(localized: $0) } == "Answers · 12 ms")
        #expect(wifi.addresses.map(\.id) == [home, office])
        #expect(wifi.routeToUse?.canonicalString == office)
        #expect(cloudflare.state == .works)
        #expect(cloudflare.addresses.count == 2)
        #expect(cloudflare.step == .cloudflare(hostname: "office.example.com"))

        let refused = try MacWayRow(.cloudflare, in: facts([
            at(tunnel, .unreachable(.timedOut)),
            at(otherTunnel, .authFailed(.cloudflareAccessDenied))
        ]))
        #expect(String(localized: refused.line)
            == "Cloudflare does not let you in. Ask the owner of the address for access.")
        #expect(refused.routeToUse == nil)
    }
}

extension MacWaysTests {
    struct Head: Sendable, CustomTestStringConvertible {
        let outlook: WaysOutlook
        let way: MacWay
        let state: WayState
        let facts: MacWaysFacts
        let sentence: String

        var testDescription: String {
            sentence
        }
    }

    @Test("One sentence says if the Mac opens from here [control:mac-ways-sentence]", arguments: try [
        Head(
            outlook: .inUse(.wifi),
            way: .wifi,
            state: .works,
            facts: facts([at(home), at(node, .reachable(latencyMs: 1))]) { $0.inUse = .wifi },
            sentence: "Connected on this network"
        ),
        Head(
            outlook: .opens(.tailscale),
            way: .tailscale,
            state: .works,
            facts: facts([at(home, .unreachable(.timedOut)), at(node, .reachable(latencyMs: 64))]),
            sentence: "Opens from here with Tailscale"
        ),
        Head(
            outlook: .noNetwork,
            way: .wifi,
            state: .broken,
            facts: facts([at(home)]) { $0.state = .missed(.noNetwork) },
            sentence: "This device has no network."
        ),
        Head(
            outlook: .noAddress,
            way: .wifi,
            state: .notSetUp,
            facts: facts([]),
            sentence: "This Mac has no saved address. Pair it again."
        ),
        Head(
            outlook: .asleep,
            way: .wifi,
            state: .broken,
            facts: facts([at(home)], check: .notYet) { $0.state = .known(.asleep, battery: nil) },
            sentence: "This Mac is asleep. Vetro checks it only when you ask."
        ),
        Head(
            outlook: .checking,
            way: .wifi,
            state: .looking,
            facts: facts([at(home)], check: .running) { $0.state = .known(.asleep, battery: nil) },
            sentence: "Checking each way to this Mac…"
        ),
        Head(
            outlook: .notStarted,
            way: .wifi,
            state: .broken,
            facts: facts([at(home)]),
            sentence: "The check did not start. Try again."
        ),
        Head(
            outlook: .closed,
            way: .tailscale,
            state: .broken,
            facts: facts([at(node, .unreachable(.timedOut))], reach: .findingRoute),
            sentence: "Does not open from here now"
        )
    ])
    func oneSentenceSaysIfTheMacOpens(head: Head) {
        let ways = MacWays(head.facts)
        #expect(ways.outlook == head.outlook)
        #expect(ways.shownWay == head.way)
        #expect(ways.outlook.state == head.state)
        #expect(String(localized: ways.outlook.sentence) == head.sentence)
    }

    @Test("A silent Wi-Fi never says that a Mac sleeps that answers another way [control:mac-ways-awake]")
    func silentWiFiOfAnAwakeMacNamesNoSleep() throws {
        let silent = try at(home, .unreachable(.timedOut))
        let answers = try facts([silent, at(node, .reachable(latencyMs: 64))])
        let connected = try facts([silent, at(node)], reach: .connected) { $0.inUse = .tailscale }
        for facts in [answers, connected] {
            #expect(String(localized: MacWayRow(.wifi, in: facts).line) == "Away from its Wi-Fi")
        }
    }

    @Test("A page asks by itself only when somebody sees it and the Mac can answer [control:mac-ways-due]")
    func pageAsksOnlyWhenItIsDue() {
        func reason(
            endpoints: [String] = [home],
            network: NetworkPathSnapshot? = NetworkPathSnapshot(isSatisfied: true, kind: .wifi),
            isActive: Bool = true,
            isPageOpen: Bool = false,
            isAsleep: Bool = false
        ) -> WayCheckReason {
            WayCheckReason(
                endpoints: endpoints,
                network: network,
                isTailscaleRunning: false,
                isActive: isActive,
                isPageOpen: isPageOpen,
                isAsleep: isAsleep
            )
        }
        #expect(reason().isDue)
        #expect(reason(network: nil).isDue)
        #expect(!reason(endpoints: []).isDue)
        #expect(!reason(network: NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)).isDue)
        #expect(!reason(isActive: false).isDue)
        #expect(!reason(isPageOpen: true).isDue)
        #expect(!reason(isAsleep: true).isDue)
    }
}
