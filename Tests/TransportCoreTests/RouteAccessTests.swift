import Testing
@testable import TransportCore

@Suite("Route Access for Each Host and Tier")
struct RouteAccessTests {
    private struct Row {
        let route: TransportRoute
        let allowance: HostAllowance
        let expected: RouteAccess
    }

    @Test(
        "Free passes LAN and included Host tailnet only. Personal and self-built pass all [control:free-route-access]"
    )
    func routeAccessPerClass() throws {
        for row in try Self.rows() {
            #expect(routeAccess(row.route, for: row.allowance) == row.expected, "\(row.allowance) \(row.route)")
        }
    }

    private static func rows() throws -> [Row] {
        let localNetwork = TransportRoute.localNetwork(host: "192.168.1.20", port: 47800)
        let tailnet = try TransportRoute.tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net"))
        let namedTunnel = TransportRoute.cloudflareNamedTunnel(hostname: "studio.example.com")
        let quickTunnel = TransportRoute.cloudflareQuickTunnel(hostname: "calm-river.trycloudflare.com")
        return [
            Row(route: localNetwork, allowance: .free(.extra), expected: .allowed),
            Row(route: tailnet, allowance: .free(.included), expected: .allowed),
            Row(route: tailnet, allowance: .free(.extra), expected: .needsPersonal(.extraHost)),
            Row(route: namedTunnel, allowance: .free(.included), expected: .needsPersonal(.cloudflareTunnel)),
            Row(route: quickTunnel, allowance: .free(.extra), expected: .needsPersonal(.cloudflareTunnel)),
            Row(route: namedTunnel, allowance: .personal, expected: .allowed),
            Row(route: quickTunnel, allowance: .selfBuilt, expected: .allowed)
        ]
    }
}
