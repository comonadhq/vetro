import Foundation
import Testing
import TransportCore
@testable import VetroClient

@Suite("The way on the connecting page")
struct ConnectingWayTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let endpoints: [String]
        var chosen: String?
        var answered: String?
        var isRemoteFirst = false
        let way: MacWay
    }

    private static let lan = "lan://192.168.1.24:47800"
    private static let tailnet = "ts://studio.tail1a2b3.ts.net"
    private static let tunnel = "cf://mac.example.com"

    @Test("The page draws the way that Vetro dials, also on cellular [control:connecting-way]", arguments: [
        Row(testDescription: "at home", endpoints: [lan, tailnet], way: .wifi),
        Row(testDescription: "on cellular", endpoints: [lan, tailnet], isRemoteFirst: true, way: .tailscale),
        Row(testDescription: "on cellular, tunnel", endpoints: [lan, tunnel], isRemoteFirst: true, way: .cloudflare),
        Row(testDescription: "on cellular, only local", endpoints: [lan], isRemoteFirst: true, way: .wifi),
        Row(testDescription: "answered", endpoints: [lan, tailnet], answered: tailnet, way: .tailscale),
        Row(
            testDescription: "answered at home, now on cellular",
            endpoints: [lan, tailnet],
            answered: lan,
            isRemoteFirst: true,
            way: .tailscale
        ),
        Row(testDescription: "chosen", endpoints: [lan, tailnet], chosen: tailnet, answered: lan, way: .tailscale),
        Row(testDescription: "no address", endpoints: [], way: .wifi)
    ])
    func wayOfTheAttempt(row: Row) throws {
        let mac = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: String(repeating: "a", count: 64),
            endpoints: row.endpoints,
            pairedAtUnixSeconds: 1_796_558_400,
            lastConnectedAtUnixSeconds: nil
        )

        let way = try mac.wayToDial(
            chosen: row.chosen.map(TransportRoute.parse),
            answered: row.answered.map(TransportRoute.parse),
            isRemoteFirst: row.isRemoteFirst
        )

        #expect(way == row.way)
    }
}
