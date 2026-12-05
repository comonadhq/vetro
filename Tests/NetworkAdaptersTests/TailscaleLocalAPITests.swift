import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("TransportIntegration Tailscale Address Classifier")
struct TailscaleLocalAPITests {
    @Test(
        "TailscaleAddressClassifier identifies CGNAT IPv4, IPv4-mapped IPv6, and Tailscale ULA IPv6",
        arguments: [
            ("100.64.0.0", true),
            ("100.64.0.1", true),
            ("100.100.100.100", true),
            ("100.127.255.255", true),
            ("::ffff:100.80.12.5", true),
            ("::ffff:6450:0c05", true),
            ("fd7a:115c:a1e0::1", true),
            ("[fd7a:115c:a1e0::42]%utun4", true),
            ("100.63.255.255", false),
            ("100.128.0.0", false),
            ("192.168.1.42", false),
            ("127.0.0.1", false),
            ("::1", false),
            ("::ffff:192.168.1.42", false),
            ("fe80::1", false),
            ("fd7a:115c:a1e1::1", false)
        ]
    )
    func addressClassifierDistinguishesTailscaleRanges(address: String, expected: Bool) {
        #expect(TailscaleAddressClassifier.isTailscaleIPAddress(address) == expected)
    }

    @Test("Bracketed IPv6 LAN TransportRoutes round-trip cleanly")
    func ipv6TransportRoutesRoundTrip() throws {
        let lanV6 = try TransportRoute.parse("lan://[fe80::1]:7443")
        #expect(lanV6 == .localNetwork(host: "fe80::1", port: 7443))
        #expect(lanV6.canonicalString == "lan://[fe80::1]:7443")
    }
}
