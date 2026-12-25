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

    @Test("Malformed or unsafe endpoints are rejected [control:quick-tunnel-host-strict]", arguments: [
        "http://192.168.1.42:7443",
        "lan://192.168.1.42:0",
        "ts://100.80.12.5:7443",
        "cf://mac.example.com:8443",
        "cfq://evil.example.com",
        "cfq://.trycloudflare.com",
        "cfq://a..trycloudflare.com",
        "cfq://-a.trycloudflare.com",
        "cfq://a.trycloudflare.com.",
        "cfq://a.trycloudflare.com@b.trycloudflare.com",
        "cfq://a.trycloudflare.com/more",
        "cf://mac.example.com?next=other.example.com",
        "lan://person:word@192.168.1.10:54321",
        "lan://192.168.1.10:54321#part",
        "lan://bad host:7443"
    ])
    func invalidEndpointsRejected(raw: String) {
        #expect(throws: TransportError.self) {
            _ = try TransportRoute.parse(raw)
        }
    }

    @Test("FailoverPlanner nextCycle exposes ordered cycle routes and capped backoff [control:failover-priority-order]")
    func failoverNextCycleOrderingAndBackoff() throws {
        let routes: [TransportRoute] = [
            .cloudflareQuickTunnel(hostname: "quick.trycloudflare.com"),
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
            .cloudflareNamedTunnel(hostname: "mac.example.com"),
            .cloudflareQuickTunnel(hostname: "quick.trycloudflare.com")
        ])
        #expect(cycle0.attempts.map(\.delayBeforeAttemptMs) == [0, 150, 150, 150])

        let cycle1 = try planner.nextCycle()
        #expect(cycle1.cycleNumber == 1)
        #expect(cycle1.cycleDelayMs == 400)
        #expect(cycle1.attempts.map(\.route) == cycle0.attempts.map(\.route))
        #expect(cycle1.attempts.map(\.delayBeforeAttemptMs) == [400, 150, 150, 150])

        #expect(throws: TransportError.retriesExhausted) {
            _ = try planner.nextCycle()
        }

        planner.resetForNetworkChange()
        #expect(try planner.nextCycle() == cycle0)
    }
}
