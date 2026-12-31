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
    struct Row: Sendable {
        let way: MacWay
        let name: String
        let line: String
        let connected: String
        let symbol: String
    }

    private static let table = [
        Row(
            way: .wifi,
            name: "Wi-Fi",
            line: "At home, on the same Wi-Fi or cable network",
            connected: "Connected on this network",
            symbol: "wifi"
        ),
        Row(
            way: .tailscale,
            name: "Tailscale",
            line: "From anywhere, with your own account",
            connected: "Connected with Tailscale",
            symbol: "point.3.connected.trianglepath.dotted"
        ),
        Row(
            way: .cloudflare,
            name: "Cloudflare",
            line: "From anywhere, on your own web address",
            connected: "Connected with Cloudflare",
            symbol: "cloud.fill"
        )
    ]

    @Test("The three ways keep their order, names, lines and symbols on both apps [control:mac-way-table]")
    func table() {
        #expect(MacWay.allCases == Self.table.map(\.way))
        for row in Self.table {
            #expect(row.way.name.key == row.name)
            #expect(row.way.line.key == row.line)
            #expect(row.way.connectedLine.key == row.connected)
            #expect(row.way.systemImage == row.symbol)
        }
    }

    @Test("Each address belongs to one way, and a Quick Tunnel is Cloudflare [control:mac-way-of-route]")
    func wayOfEachRoute() throws {
        let tailnet = try TransportRoute.tailnet(TailnetRoute(magicDNSName: "studio.tail1a2b3.ts.net"))

        #expect(MacWay(.localNetwork(host: "192.168.1.24", port: 47800)) == .wifi)
        #expect(MacWay(tailnet) == .tailscale)
        #expect(MacWay(.cloudflareNamedTunnel(hostname: "mac.example.com")) == .cloudflare)
        #expect(MacWay(.cloudflareQuickTunnel(hostname: "calm-sea.trycloudflare.com")) == .cloudflare)
    }

    @Test("The Mac is at the left, and only the Wi-Fi house holds the phone [control:way-diagram-places]")
    func placesOfTheDrawing() {
        for way in MacWay.allCases {
            let plan = WayPlan(way)
            let page = CGRect(origin: .zero, size: WayPlan.size)

            #expect(plan.mac.maxX < plan.sign.x && plan.sign.x < plan.phone.minX)
            #expect(page.contains(plan.house) && page.contains(plan.phone))
            #expect(plan.house.contains(plan.mac))
            #expect(plan.house.contains(plan.phone) == (way == .wifi))
            #expect(plan.house.intersects(plan.phone) == (way == .wifi))
            #expect(plan.rods.count == (way == .cloudflare ? 2 : 1))
        }
    }

    @Test("Only a broken way has a gap, and the gap is between the sign and the phone [control:way-diagram-gap]")
    func gapOfABrokenWay() throws {
        for way in MacWay.allCases {
            let plan = WayPlan(way)
            for state in WayState.allCases where state != .broken {
                #expect(plan.pieces(state) == [plan.rodStart ... plan.rodEnd])
            }
            let pieces = plan.pieces(.broken)
            let near = try #require(pieces.first)
            let far = try #require(pieces.last)

            #expect(pieces.count == 2)
            #expect(near.lowerBound == plan.rodStart && far.upperBound == plan.rodEnd)
            #expect(near.upperBound > plan.sign.x + WayPlan.signRadius)
            #expect(far.lowerBound - near.upperBound == WayPlan.gap)
        }
    }
}
