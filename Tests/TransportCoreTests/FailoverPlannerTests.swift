import Testing
@testable import TransportCore

@Suite("FailoverPlanner and EndpointProfile Laws")
struct FailoverPlannerTests {
    private let studioTailnet: TailnetRoute

    init() throws {
        studioTailnet = try TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")
    }

    @Test("EndpointProfile parse/canonical round-trip law", arguments: [
        "lan://192.168.1.42:7443",
        "ts://studio-vetro.tail1a2b3.ts.net",
        "cf://mac.example.com",
        "cfq://amber-fox.trycloudflare.com"
    ])
    func endpointRoundTrips(raw: String) throws {
        let route = try TransportRoute.parse(raw)
        #expect(route.canonicalString == raw)
    }

    @Test("Malformed or unsafe endpoints are rejected", arguments: [
        "http://192.168.1.42:7443",
        "lan://192.168.1.42:0",
        "ts://100.80.12.5:7443",
        "cf://mac.example.com:8443",
        "cfq://evil.example.com",
        "lan://bad host:7443"
    ])
    func invalidEndpointsRejected(raw: String) {
        #expect(throws: TransportError.self) {
            _ = try TransportRoute.parse(raw)
        }
    }

    @Test(
        "Failover orders LAN -> Tailscale -> Cloudflare Named -> Quick [control:failover-priority-order]"
    )
    func failoverOrderingAndBackoff() throws {
        let routes: [TransportRoute] = [
            .cloudflareQuickTunnel(hostname: "quick.trycloudflare.com"),
            .cloudflareNamedTunnel(hostname: "mac.example.com"),
            .tailnet(studioTailnet),
            .localNetwork(host: "192.168.1.10", port: 7443)
        ]

        var planner = try FailoverPlanner(routes: routes, baseBackoffMs: 500, maxBackoffMs: 1000, maxCycles: 2)

        let first = try planner.nextAttempt()
        #expect(first == FailoverAttempt(
            route: .localNetwork(host: "192.168.1.10", port: 7443),
            delayBeforeAttemptMs: 0,
            cycleNumber: 0
        ))
        #expect(try planner.nextAttempt().route == .tailnet(studioTailnet))
        #expect(try planner.nextAttempt().route == .cloudflareNamedTunnel(hostname: "mac.example.com"))
        #expect(try planner.nextAttempt().route == .cloudflareQuickTunnel(hostname: "quick.trycloudflare.com"))

        let cycle2First = try planner.nextAttempt()
        #expect(cycle2First.route == .localNetwork(host: "192.168.1.10", port: 7443))
        #expect(cycle2First.delayBeforeAttemptMs == 500)
        #expect(cycle2First.cycleNumber == 1)

        _ = try planner.nextAttempt()
        _ = try planner.nextAttempt()
        _ = try planner.nextAttempt()

        #expect(throws: TransportError.retriesExhausted) {
            _ = try planner.nextAttempt()
        }

        planner.resetForNetworkChange()
        #expect(try planner.nextAttempt() == first)
    }

    @Test("Free remote filtering removes remote routes while keeping LAN and fails when none remain")
    func freeFilteringRemovesRemoteRoutes() throws {
        let mixed: [TransportRoute] = [
            .cloudflareQuickTunnel(hostname: "quick.trycloudflare.com"),
            .cloudflareNamedTunnel(hostname: "mac.example.com"),
            .tailnet(studioTailnet),
            .localNetwork(host: "192.168.1.10", port: 7443)
        ]

        let planner = try FailoverPlanner(routes: mixed, allowRemote: false)
        #expect(planner.orderedRoutes == [.localNetwork(host: "192.168.1.10", port: 7443)])

        let remoteOnly: [TransportRoute] = [
            .tailnet(studioTailnet),
            .cloudflareNamedTunnel(hostname: "mac.example.com")
        ]
        #expect(throws: TransportError.noAvailableRoutes) {
            _ = try FailoverPlanner(routes: remoteOnly, allowRemote: false)
        }

        let fullPlanner = try FailoverPlanner(routes: mixed, allowRemote: true)
        let lanOnly = try fullPlanner.filtered(allowRemote: false)
        #expect(lanOnly.orderedRoutes == [.localNetwork(host: "192.168.1.10", port: 7443)])
    }

    @Test("FailoverPlanner nextCycle exposes ordered cycle routes and capped backoff")
    func failoverNextCycleOrderingAndBackoff() throws {
        let routes: [TransportRoute] = [
            .cloudflareNamedTunnel(hostname: "mac.example.com"),
            .tailnet(studioTailnet),
            .localNetwork(host: "192.168.1.10", port: 7443)
        ]
        var planner = try FailoverPlanner(routes: routes, baseBackoffMs: 400, maxBackoffMs: 800, maxCycles: 2)

        let cycle0 = try planner.nextCycle()
        #expect(cycle0.cycleNumber == 0)
        #expect(cycle0.cycleDelayMs == 0)
        #expect(cycle0.attempts.map(\.route) == [
            .localNetwork(host: "192.168.1.10", port: 7443),
            .tailnet(studioTailnet),
            .cloudflareNamedTunnel(hostname: "mac.example.com")
        ])
        #expect(cycle0.attempts.map(\.delayBeforeAttemptMs) == [0, 150, 150])

        let cycle1 = try planner.nextCycle()
        #expect(cycle1.cycleNumber == 1)
        #expect(cycle1.cycleDelayMs == 400)
        #expect(cycle1.attempts.map(\.delayBeforeAttemptMs) == [400, 150, 150])

        #expect(throws: TransportError.retriesExhausted) {
            _ = try planner.nextCycle()
        }
    }
}
