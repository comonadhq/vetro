import Testing
@testable import TransportCore

@Suite("FailoverPlanner and EndpointProfile Laws")
struct FailoverPlannerTests {
    @Test("EndpointProfile parse/canonical round-trip law", arguments: [
        "lan://192.168.1.42:7443",
        "ts://100.80.12.5:7443",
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
            .tailscaleDirect(host: "100.64.0.10", port: 7443),
            .localNetwork(host: "192.168.1.10", port: 7443)
        ]

        var planner = try FailoverPlanner(routes: routes, baseBackoffMs: 500, maxBackoffMs: 1000, maxCycles: 2)

        let first = try planner.nextAttempt()
        #expect(first == FailoverAttempt(
            route: .localNetwork(host: "192.168.1.10", port: 7443),
            delayBeforeAttemptMs: 0,
            cycleNumber: 0
        ))
        #expect(try planner.nextAttempt().route == .tailscaleDirect(host: "100.64.0.10", port: 7443))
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
}
