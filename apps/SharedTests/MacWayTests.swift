import Foundation
import Testing
import TransportCore
#if os(iOS)
    @testable import VetroClient
#else
    @testable import VetroHost
#endif

@Suite("The ways to the Mac")
struct MacWayTests {
    @Test("Each address belongs to one way, and a Quick Tunnel is Cloudflare [control:mac-way-of-route]")
    func wayOfEachRoute() throws {
        let tailnet = try TransportRoute.tailnet(TailnetRoute(magicDNSName: "studio.tail1a2b3.ts.net"))

        #expect(MacWay(.localNetwork(host: "192.168.1.24", port: 47800)) == .wifi)
        #expect(MacWay(tailnet) == .tailscale)
        #expect(MacWay(.cloudflareNamedTunnel(hostname: "mac.example.com")) == .cloudflare)
        #expect(MacWay(.cloudflareQuickTunnel(hostname: "calm-sea.trycloudflare.com")) == .cloudflare)
    }
}
