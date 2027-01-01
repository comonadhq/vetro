import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host Wake-on-LAN MAC Sharing")
@MainActor
struct HostWakeOnLANTests {
    @Test(
        "HostNetworkAddressResolver ranks LAN en* MACs and filters virtual adapters [control:host-wake-mac-sharing]"
    )
    func selectWakeMACAddressesFiltersAndRanks() throws {
        let wifiMAC = try MACAddress(parsing: "02:aa:bb:cc:dd:01")
        let ethMAC = try MACAddress(parsing: "02:aa:bb:cc:dd:02")
        let linkLocalMAC = try MACAddress(parsing: "02:aa:bb:cc:dd:03")
        let thunderboltMAC = try MACAddress(parsing: "02:aa:bb:cc:dd:04")
        let awdlMAC = try MACAddress(parsing: "02:aa:bb:cc:dd:99")
        let bridgeMAC = try MACAddress(parsing: "02:aa:bb:cc:dd:98")
        let downMAC = try MACAddress(parsing: "02:aa:bb:cc:dd:97")

        let ipv4Candidates = [
            InterfaceAddress(interfaceName: "lo0", ipv4Address: "127.0.0.1", isLoopback: true),
            InterfaceAddress(interfaceName: "utun4", ipv4Address: "100.88.1.4", isLoopback: false),
            InterfaceAddress(interfaceName: "en5", ipv4Address: "192.168.1.42", isLoopback: false),
            InterfaceAddress(interfaceName: "en0", ipv4Address: "10.0.0.12", isLoopback: false),
            InterfaceAddress(interfaceName: "en6", ipv4Address: "169.254.10.20", isLoopback: false)
        ]
        let linkCandidates = [
            makeLink("awdl0", mac: awdlMAC),
            makeLink("bridge0", mac: bridgeMAC),
            makeLink("en9", mac: downMAC, up: false),
            makeLink("en1", mac: thunderboltMAC),
            makeLink("en6", mac: linkLocalMAC),
            makeLink("en5", mac: ethMAC),
            makeLink("en4", mac: ethMAC),
            makeLink("en0", mac: wifiMAC)
        ]

        let selected = HostNetworkAddressResolver.selectWakeMACAddresses(
            ipv4Candidates: ipv4Candidates,
            linkCandidates: linkCandidates
        )
        #expect(selected == [wifiMAC, ethMAC])
    }

    @Test("A network port with only a 169.254 address gives no wake address [control:wake-no-link-local]")
    func linkLocalPortGivesNoWakeAddress() throws {
        let mac = try MACAddress(parsing: "02:aa:bb:cc:dd:03")
        let selfAssigned = InterfaceAddress(interfaceName: "en6", ipv4Address: "169.254.1.2", isLoopback: false)
        let fromTheRouter = InterfaceAddress(interfaceName: "en6", ipv4Address: "192.168.1.7", isLoopback: false)

        #expect(HostNetworkAddressResolver.selectWakeMACAddresses(
            ipv4Candidates: [selfAssigned],
            linkCandidates: [makeLink("en6", mac: mac)]
        ).isEmpty)
        #expect(HostNetworkAddressResolver.selectWakeMACAddresses(
            ipv4Candidates: [selfAssigned, fromTheRouter],
            linkCandidates: [makeLink("en6", mac: mac)]
        ) == [mac])
    }

    @Test("Host pairing offer embeds deduplicated unicast wake MACs only when wakeOnLAN feature is enabled")
    func pairingOfferIncludesWakeMACAddressesWhenEnabled() async throws {
        let hostKey = NoisePrivateKey()
        let firstMAC = try MACAddress(parsing: "02:11:22:33:44:55")
        let secondMAC = try MACAddress(parsing: "a4:83:e7:10:20:30")
        let now: Int64 = 1_750_000_000

        let modern = try makeController(
            hostKey: hostKey,
            pairedKeys: [],
            wakeMACs: [firstMAC, firstMAC, secondMAC],
            localFeatures: .v1Baseline,
            clock: { now }
        )
        try await modern.startHosting(port: 0)
        let modernOffer = try await modern.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let decodedModern = try PairingPayload.decodeURI(modernOffer.qrURI, nowUnixSeconds: now)
        #expect(decodedModern.wakeMACAddresses == [firstMAC.canonicalString, secondMAC.canonicalString])
        await modern.stopHosting()

        let legacy = try makeController(
            hostKey: hostKey,
            pairedKeys: [],
            wakeMACs: [firstMAC],
            localFeatures: ProtocolFeatureSet.v1Baseline.subtracting(.wakeOnLAN),
            clock: { now }
        )
        try await legacy.startHosting(port: 0)
        defer { Task { await legacy.stopHosting() } }
        let legacyOffer = try await legacy.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let decodedLegacy = try PairingPayload.decodeURI(legacyOffer.qrURI, nowUnixSeconds: now)
        #expect(decodedLegacy.wakeMACAddresses.isEmpty)
    }

    @Test("Host sends hostWakeInfo after welcome when both peers negotiate wakeOnLAN")
    func hostSendsWakeInfoWhenNegotiated() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let expectedMAC = try MACAddress(parsing: "02:11:22:33:44:55")

        let controller = try makeController(
            hostKey: hostKey,
            pairedKeys: [clientKey.publicKey],
            wakeMACs: [expectedMAC],
            localFeatures: .v1Baseline,
            clock: { 1_750_000_000 }
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)

        let modernClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await modernClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let modernHello = try ControlMessage.hello(
            HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: .v1Baseline)
        ).encode()
        try await modernClient.sendFrame(WireFrame(channel: .control, payload: modernHello))

        var receivedWakeInfo: HostWakeInfo?
        for _ in 0 ..< 8 {
            let frame = try await modernClient.receiveFrame()
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload)
            else {
                continue
            }
            if case let .hostWakeInfo(info) = message {
                receivedWakeInfo = info
                break
            }
        }
        let expectedInfo = try HostWakeInfo(macAddresses: [expectedMAC])
        #expect(receivedWakeInfo == expectedInfo)
        await modernClient.close()
    }

    @Test("Host omits hostWakeInfo for peers without wakeOnLAN feature bit")
    func hostOmitsWakeInfoWhenUnnegotiated() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let expectedMAC = try MACAddress(parsing: "02:11:22:33:44:55")

        let controller = try makeController(
            hostKey: hostKey,
            pairedKeys: [clientKey.publicKey],
            wakeMACs: [expectedMAC],
            localFeatures: .v1Baseline,
            clock: { 1_750_000_000 }
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)

        let legacyClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await legacyClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let legacyHello = try ControlMessage.hello(
            HelloPayload(
                deviceName: "Legacy iPhone",
                supportsHEVC: true,
                features: ProtocolFeatureSet.v1Baseline.subtracting(.wakeOnLAN)
            )
        ).encode()
        try await legacyClient.sendFrame(WireFrame(channel: .control, payload: legacyHello))

        let pingBytes = try ControlMessage.ping(timestampMs: 42).encode()
        try await legacyClient.sendFrame(WireFrame(channel: .control, payload: pingBytes))

        var legacySawWakeInfo = false
        var legacySawPong = false
        for _ in 0 ..< 8 {
            let frame = try await legacyClient.receiveFrame()
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload)
            else {
                continue
            }
            if case .hostWakeInfo = message {
                legacySawWakeInfo = true
            }
            if case .pong(timestampMs: 42) = message {
                legacySawPong = true
                break
            }
        }
        #expect(legacySawPong)
        #expect(!legacySawWakeInfo)
        await legacyClient.close()
    }
}

private extension HostWakeOnLANTests {
    func makeLink(
        _ name: String,
        mac: MACAddress,
        up: Bool = true
    ) -> InterfaceLinkAddress {
        InterfaceLinkAddress(
            interfaceName: name,
            macAddress: mac,
            isEthernet: true,
            isLoopback: false,
            isUpAndRunning: up
        )
    }

    func makeController(
        hostKey: NoisePrivateKey,
        pairedKeys: [NoisePublicKey],
        wakeMACs: [MACAddress],
        localFeatures: ProtocolFeatureSet,
        clock: @escaping HostQuicServer.Clock
    ) throws -> HostSessionController {
        let peers = pairedKeys.enumerated().map { index, key in
            PairedPeer(id: "peer-\(index)", name: "iPhone \(index)", publicKey: key, pairedAtUnixSeconds: 1000)
        }
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        return try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: peers),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            wakeMACResolver: { wakeMACs },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            clock: clock,
            localProtocolFeatures: localFeatures
        )
    }
}
