import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import RateControl
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Tailscale Discovery, Multi-Route Offers, and Capture Profile Tests")
@MainActor
struct HostTailscaleTests {
    @Test("HostNetworkAddressResolver excludes Tailscale CGNAT addresses from LAN IPv4 selection")
    func lanResolverExcludesTailscaleCGNATAddresses() {
        let onlyTailscaleAndLinkLocal = [
            InterfaceAddress(interfaceName: "utun4", ipv4Address: "100.80.12.5", isLoopback: false),
            InterfaceAddress(interfaceName: "en0", ipv4Address: "169.254.10.20", isLoopback: false)
        ]
        #expect(HostNetworkAddressResolver.selectPreferredIPv4(from: onlyTailscaleAndLinkLocal) == "169.254.10.20")

        let tailscaleOnly = [
            InterfaceAddress(interfaceName: "utun4", ipv4Address: "100.64.0.10", isLoopback: false),
            InterfaceAddress(interfaceName: "lo0", ipv4Address: "127.0.0.1", isLoopback: true)
        ]
        #expect(HostNetworkAddressResolver.selectPreferredIPv4(from: tailscaleOnly) == nil)
    }

    @Test("Host discovers Tailscale route via LocalAPI and advertises LAN plus ts:// in QR [control:ts-host-discovery]")
    func hostDiscoversTailscaleRouteAndAdvertisesMultiRouteQR() async throws {
        let tailnetRoute = try TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")
        let statusSource = try StubHostSelfStatusSource(
            statusResult: .success(
                TailscaleSelfStatus(
                    backendState: "Running",
                    tailscaleIPs: ["100.80.12.5"],
                    tailnetRoute: tailnetRoute,
                    stableNodeID: TailnetStableNodeID(validating: "nStudio1CNTRL"),
                    isOnline: true
                )
            )
        )
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "192.168.1.42" },
            tailnetSelfStatusSource: statusSource
        )

        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        #expect(controller.tailscaleRoute == .tailnet(tailnetRoute))

        let offer = try await controller.beginPairing(mode: .qrCode)
        let payload = try PairingPayload.decodeURI(offer.qrURI, nowUnixSeconds: Int64(Date().timeIntervalSince1970))
        #expect(payload.endpoints == ["lan://192.168.1.42:\(port)", "ts://studio-vetro.tail1a2b3.ts.net"])
        #expect(payload.stableNodeID == "nStudio1CNTRL")
        let manualOffer = try await controller.beginPairing(mode: .manualDetails)
        #expect(
            manualOffer.manualCopyableEndpoints == [
                ManualOfferEndpoint(title: "LAN Address", value: "lan://192.168.1.42:\(port)"),
                ManualOfferEndpoint(title: "Tailscale Address", value: "ts://studio-vetro.tail1a2b3.ts.net")
            ]
        )
        await controller.stopHosting()
    }

    @Test("Host keeps LAN active when Tailscale fails and supports ts://-only pairing when LAN is absent")
    func hostFallsBackCleanlyBetweenLANOnlyAndTailscaleOnly() async throws {
        let offlineStatus = StubHostSelfStatusSource(
            statusResult: .failure(.tailscaleLocalAPIUnavailable("not running"))
        )
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let lanOnlyController = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "LAN Only Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "192.168.1.42" },
            tailnetSelfStatusSource: offlineStatus
        )
        try await lanOnlyController.startHosting(port: 0)
        #expect(lanOnlyController.isHosting)
        #expect(lanOnlyController.tailscaleRoute == nil)
        let lanOffer = try await lanOnlyController.beginPairing(mode: .qrCode)
        #expect(lanOffer.advertisedRoutes.count == 1)
        await lanOnlyController.stopHosting()

        let remoteRoute = try TailnetRoute.parse("ts://remote-vetro.tail1a2b3.ts.net")
        let activeStatus = StubHostSelfStatusSource(
            statusResult: .success(
                TailscaleSelfStatus(
                    backendState: "Running",
                    tailscaleIPs: ["100.80.12.9"],
                    tailnetRoute: remoteRoute,
                    isOnline: true
                )
            )
        )
        let tsOnlyController = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Remote Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { nil },
            tailnetSelfStatusSource: activeStatus
        )
        try await tsOnlyController.startHosting(port: 0)
        let tsOffer = try await tsOnlyController.beginPairing(mode: .qrCode)
        #expect(tsOffer.advertisedRoutes == [.tailnet(remoteRoute)])
        #expect(tsOffer.manualHostAddress == "remote-vetro.tail1a2b3.ts.net")
        await tsOnlyController.stopHosting()
    }

    @Test("Tailscale peer uses the tailnet capture profile, probe leaves badge off, and policy tightens live")
    func tailscaleSessionUsesTailscaleProfileAndRespectsPolicyTightening() async throws {
        let hostKey = NoisePrivateKey()
        let recordedConfigs = Mutex<[VideoEncoderConfiguration]>([])
        let controller = makeTailscaleCaptureController(hostKey: hostKey) { config in
            recordedConfigs.withLock { $0.append(config) }
        }

        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")

        let clientKey = NoisePrivateKey()
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        #expect(controller.activeTransportKind == .tailscaleDirect)
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }
        #expect(recordedConfigs.withLock { $0.last?.targetBitrateBps } == TransportProfile.tailnet.initialBitrateBps)

        let keyDown = try SurfaceInput(
            surfaceRevision: 1,
            event: .key(scancode: 6, isDown: true, modifiers: [.command])
        ).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: keyDown))
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        await controller.setTailscalePeerPolicy(.allowedLogins(["other@example.com"]))
        try await waitUntilMain { !controller.isSharingBadgeVisible }
        #expect(await controller.inputEngine.hasHeldInputs == false)
        await client.close()

        await controller.setTailscalePeerPolicy(.allowedLogins(["alex@example.com"]))
        let engine = ConnectionCheckEngine(
            clientStaticKey: clientKey,
            tailnetDialEndpoint: { _ in QuicDialEndpoint(host: "127.0.0.1", port: port) }
        )
        let probeResult = try await engine.diagnoseRoute(
            .tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")),
            hostPublicKey: hostKey.publicKey,
            canUseBYORemote: true,
            timeoutSeconds: 2.0
        )
        #expect(probeResult.status.isReachable)
        #expect(controller.isSharingBadgeVisible == false)
        #expect(controller.isCaptureActive == false)
        await controller.stopHosting()
    }

    @Test("Host menu Tailscale peer policy selection parses logins and tags and updates live server")
    func hostTailscalePolicyDraftUpdatesLivePolicy() async throws {
        let controller = makeTailscaleCaptureController(hostKey: NoisePrivateKey()) { _ in }
        try await controller.startHosting(port: 0)
        #expect(controller.tailscalePolicyMode == .anyPeer)

        await controller.applyTailscalePeerPolicyDraft(
            mode: .allowedLogins,
            filterText: "alex@example.com,  sam@example.com  "
        )
        #expect(controller.tailscalePolicyMode == .allowedLogins)
        #expect(controller.tailscalePeerPolicy == .allowedLogins(["alex@example.com", "sam@example.com"]))

        await controller.applyTailscalePeerPolicyDraft(
            mode: .allowedTags,
            filterText: "tag:personal, tag:ipad"
        )
        #expect(controller.tailscalePolicyMode == .allowedTags)
        #expect(controller.tailscalePeerPolicy == .allowedTags(["tag:personal", "tag:ipad"]))

        await controller.applyTailscalePeerPolicyDraft(mode: .anyPeer, filterText: "")
        #expect(controller.tailscalePolicyMode == .anyPeer)
        #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)

        await controller.selectTailscalePolicyMode(.allowedLogins)
        #expect(controller.tailscalePolicyMode == .allowedLogins)
        #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)

        await controller.selectTailscalePolicyMode(.allowedTags)
        #expect(controller.tailscalePolicyMode == .allowedTags)
        #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)

        controller.tailscalePolicyFilterText = " , , "
        #expect(controller.canApplyTailscalePeerPolicyDraft == false)
        await controller.applyTailscalePeerPolicyDraft(mode: .allowedLogins, filterText: " , , ")
        #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)
        await controller.applyTailscalePeerPolicyDraft(mode: .allowedTags, filterText: ",,,")
        #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)
        controller.tailscalePolicyFilterText = " , tag:personal , "
        #expect(controller.canApplyTailscalePeerPolicyDraft == true)
        await controller.stopHosting()
    }
}

@MainActor
private func makeTailscaleCaptureController(
    hostKey: NoisePrivateKey,
    onEncoderConfig: @escaping @Sendable (VideoEncoderConfiguration) -> Void
) -> HostSessionController {
    let verifier = StubHostPeerVerifier(
        whoisByAddress: [
            "100.80.12.10": .success(
                TailscalePeerIdentity(nodeID: "n-1", loginName: "alex@example.com", isOnline: true)
            )
        ]
    )
    let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
    return HostSessionController(
        hostStaticKey: hostKey,
        hostName: "Studio Mac",
        enableBonjour: false,
        peerStore: InMemoryPeerStore(),
        captureSource: StubDisplayCaptureSource(displays: [display]),
        encoderFactory: { config in
            onEncoderConfig(config)
            return ScriptedKeyframeEncoder(keyframeFlags: [true])
        },
        inputInjector: StubHIDInjector(),
        accessibilityChecker: StubAccessibilityChecker(trusted: true),
        screenRecordingChecker: StubScreenRecordingChecker(granted: true),
        displayBoundsResolver: { _ in .defaultBounds },
        lanAddressResolver: { "127.0.0.1" },
        tailnetPeerVerifier: verifier,
        tailscalePeerPolicy: .anyOnlineTailnetPeer,
        remoteAddressExtractor: { _ in "100.80.12.10" }
    )
}

private actor StubHostSelfStatusSource: TailnetSelfStatusSource {
    private let statusResult: Result<TailscaleSelfStatus, NetworkAdapterError>

    init(statusResult: Result<TailscaleSelfStatus, NetworkAdapterError>) {
        self.statusResult = statusResult
    }

    func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus {
        try statusResult.get()
    }
}

private actor StubHostPeerVerifier: TailnetPeerVerifier {
    private let whoisByAddress: [String: Result<TailscalePeerIdentity, NetworkAdapterError>]

    init(whoisByAddress: [String: Result<TailscalePeerIdentity, NetworkAdapterError>]) {
        self.whoisByAddress = whoisByAddress
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        let normalized = TailscaleAddressClassifier.normalizeIPAddress(remoteAddress)
        if let result = whoisByAddress[normalized] {
            return try result.get()
        }
        throw .tailscalePeerDenied("unknown peer \(normalized)")
    }
}
