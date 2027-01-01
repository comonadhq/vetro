import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@Suite("The address of a Mac on a network with only IPv6")
@MainActor
struct HostIPv6AddressTests {
    struct Row: Sendable {
        let ipv4: [String]
        let ipv6: [String]
        let wanted: String?
    }

    @Test("The code holds an IPv6 address only when no IPv4 address works [control:host-ipv6-address]", arguments: [
        Row(ipv4: ["en0 192.168.1.42"], ipv6: ["en0 2001:db8::10"], wanted: "192.168.1.42"),
        Row(ipv4: [], ipv6: ["en0 fe80::1", "en0 2001:db8::10"], wanted: "2001:db8::10"),
        Row(ipv4: [], ipv6: ["en0 2001:db8::10", "en0 fd00::10"], wanted: "fd00::10"),
        Row(ipv4: ["en0 192.0.0.2"], ipv6: ["en0 2001:db8::10"], wanted: "2001:db8::10"),
        Row(ipv4: ["en0 192.0.0.2"], ipv6: [], wanted: nil),
        Row(ipv4: ["en0 192.0.0.9"], ipv6: ["en0 2001:db8::10"], wanted: "192.0.0.9"),
        Row(ipv4: ["en0 169.254.7.7"], ipv6: ["en0 2001:db8::10"], wanted: "2001:db8::10"),
        Row(ipv4: ["en0 169.254.7.7"], ipv6: ["en0 fe80::1"], wanted: "169.254.7.7"),
        Row(ipv4: ["en0 192.0.0.2", "bridge100 192.168.64.1"], ipv6: ["en0 2001:db8::10"], wanted: "2001:db8::10"),
        Row(ipv4: ["bridge100 192.168.64.1"], ipv6: [], wanted: "192.168.64.1"),
        Row(ipv4: [], ipv6: ["en0 2001:db8::1 128", "en0 2001:db8::2 1024"], wanted: "2001:db8::2"),
        Row(ipv4: [], ipv6: ["en0 2001:db8::1 128"], wanted: "2001:db8::1"),
        Row(ipv4: [], ipv6: ["en0 2001:db8::1 144", "en0 2001:db8::2 4096", "en0 2001:db8::3 2"], wanted: nil),
        Row(
            ipv4: ["utun4 100.80.12.5"],
            ipv6: ["lo0 ::1", "utun4 fd00::7", "en0 fd7a:115c:a1e0::1", "en0 ff02::1", "en0 ::ffff:10.0.0.4"],
            wanted: nil
        )
    ])
    func codeHoldsAnAddressThatWorks(row: Row) throws {
        let ipv4 = row.ipv4.map { line in
            let parts = line.split(separator: " ").map(String.init)
            return InterfaceAddress(interfaceName: parts[0], ipv4Address: parts[1], isLoopback: false)
        }
        let ipv6 = try row.ipv6.map { line in
            let parts = line.split(separator: " ").map(String.init)
            return try InterfaceIPv6Address(
                interfaceName: parts[0],
                address: #require(IPv6Address(parts[1])),
                flags: InterfaceIPv6Address.Flags(rawValue: parts.count > 2 ? #require(Int32(parts[2])) : 0)
            )
        }
        #expect(HostNetworkAddressResolver.selectPreferredAddress(ipv4: ipv4, ipv6: ipv6) == row.wanted)
    }

    @Test("A phone learns only a private address inside a Session, also with IPv6 [control:host-ipv6-learn]")
    func phoneLearnsAPrivateAddress() {
        for (host, isGood) in [
            ("192.168.1.42", true), ("8.8.8.8", false), ("2001:db8::10", false), ("[fd00::10]", true), (
                "fe80::1",
                false
            )
        ] {
            #expect(HostNetworkAddressResolver.isForAPhone(host) == isGood, "\(host)")
        }
    }

    @Test("The code has the address in brackets, and a phone reaches the Mac over IPv6 [control:host-ipv6-connect]")
    func phoneReachesTheMac() async throws {
        let (hostKey, phoneKey) = (NoisePrivateKey(), NoisePrivateKey())
        let host = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "phone", name: "iPhone", publicKey: phoneKey.publicKey, pairedAtUnixSeconds: 1000)
            ]),
            captureSource: StubDisplayCaptureSource(displays: [
                DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
            ]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "::1" },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await host.startHosting(port: 0)
        let port = try #require(host.listeningPort)
        #expect(try host.buildPairingRoutes(advertisedHost: nil, port: port)
            .map(\.canonicalString) == ["lan://[::1]:\(port)"])
        let phone = ClientQuicTransport(clientStaticKey: phoneKey)
        _ = try await phone.connect(host: "::1", port: port, hostPublicKey: hostKey.publicKey)
        await phone.close()
        await host.stopHosting()
    }
}
