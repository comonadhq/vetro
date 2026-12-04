import Testing
@testable import TransportCore

@Suite("Tailnet Route Parsing")
struct TailnetRouteTests {
    @Test("A ts:// route to a MagicDNS node name parses into its node and tailnet domain", arguments: [
        ("ts://studio-vetro.tail1a2b3.ts.net", "ts://studio-vetro.tail1a2b3.ts.net"),
        ("TS://Studio-Vetro.Tail1A2B3.TS.NET", "ts://studio-vetro.tail1a2b3.ts.net")
    ])
    func validRouteParses(raw: String, canonical: String) throws {
        let route = try TailnetRoute.parse(raw)
        #expect(route.node.rawValue == "studio-vetro")
        #expect(route.domain.rawValue == "tail1a2b3.ts.net")
        #expect(route.magicDNSName == "studio-vetro.tail1a2b3.ts.net")
        #expect(route.canonicalString == canonical)
    }

    @Test("ts:// rejects a port, path, query, IP literal, other scheme, foreign suffix or bad label", arguments: [
        "ts://studio-vetro.tail1a2b3.ts.net:47800",
        "ts://studio-vetro.tail1a2b3.ts.net/pair",
        "ts://studio-vetro.tail1a2b3.ts.net?k=1",
        "ts://100.80.12.5",
        "lan://studio-vetro.tail1a2b3.ts.net",
        "ts://studio-vetro.example.com",
        "ts://studio-vetro.ts.net",
        "ts://studio_vetro.tail1a2b3.ts.net",
        "ts://studio-vetro.-tail1a2b3.ts.net"
    ])
    func invalidRouteRejected(raw: String) {
        #expect(throws: TailnetParseError.invalidRoute(raw)) {
            _ = try TailnetRoute.parse(raw)
        }
    }
}
