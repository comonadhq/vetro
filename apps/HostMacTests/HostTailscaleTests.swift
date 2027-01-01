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

    @Test("Host advertises LAN plus the ts:// route of its running Tailnet Node in QR [control:ts-host-discovery]")
    func hostDiscoversTailscaleRouteAndAdvertisesMultiRouteQR() async throws {
        let tailnetRoute = try TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "192.168.1.42" },
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        )

        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        #expect(controller.tailscaleRoute == .tailnet(tailnetRoute))
        #expect(await driver.calls.contains(.startRelay(tailnetPort: TailnetRoute.vetroPort)))

        let offer = try await controller.beginPairing(mode: .qrCode)
        let payload = try PairingPayload.decodeURI(offer.qrURI, nowUnixSeconds: Int64(Date().timeIntervalSince1970))
        #expect(payload.endpoints == ["lan://192.168.1.42:\(port)", "ts://studio-vetro.tail1a2b3.ts.net"])
        #expect(payload.stableNodeID == "nStudio1CNTRL")
        #expect(payload.signerLoginName == "owner@example.com")
        let manualOffer = try await controller.beginPairing(mode: .manualDetails)
        #expect(
            manualOffer.manualCopyableEndpoints == [
                ManualOfferEndpoint(title: "Address on This Network", value: "lan://192.168.1.42:\(port)"),
                ManualOfferEndpoint(title: "Tailscale Address", value: "ts://studio-vetro.tail1a2b3.ts.net")
            ]
        )
        await controller.stopHosting()
    }

    @Test("Host keeps LAN when its Tailnet Node is signed out and pairs over ts:// alone when LAN is absent")
    func hostFallsBackCleanlyBetweenLANOnlyAndTailscaleOnly() async throws {
        let signedOutDriver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let lanOnlyController = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "LAN Only Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "192.168.1.42" },
            hostTailnet: makeFakeHostTailnet(driver: signedOutDriver),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await lanOnlyController.startHosting(port: 0)
        #expect(lanOnlyController.isHosting)
        #expect(lanOnlyController.tailscaleRoute == nil)
        let lanOffer = try await lanOnlyController.beginPairing(mode: .qrCode)
        #expect(lanOffer.advertisedRoutes.count == 1)
        await lanOnlyController.stopHosting()

        let remoteRoute = try TailnetRoute.parse("ts://remote-vetro.tail1a2b3.ts.net")
        let runningDriver = try HostFakeTailnetDriver(
            status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf(nodeName: "remote-vetro")))
        )
        let tsOnlyController = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Remote Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { nil },
            hostTailnet: makeFakeHostTailnet(driver: runningDriver),
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
        )
        try await tsOnlyController.startHosting(port: 0)
        let tsOffer = try await tsOnlyController.beginPairing(mode: .qrCode)
        #expect(tsOffer.advertisedRoutes == [.tailnet(remoteRoute)])
        #expect(tsOffer.manualHostAddress == "remote-vetro.tail1a2b3.ts.net")
        await tsOnlyController.stopHosting()
    }

    @Test("A QR shown before sign-in is replaced by one with the ts:// route, node ID and signer when the node runs")
    func qrShownBeforeSignInIsReplacedWhenTheNodeRuns() async throws {
        let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "192.168.1.42" },
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let lanOnlyOffer = try await controller.beginPairing(mode: .qrCode)
        try await driver.setStatus(.success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())))

        await controller.performRemoteSetupAction(.signIn)
        try await waitUntilMain { hasReplacedPairingOffer(lanOnlyOffer, on: controller) }

        let offer = try #require(controller.activePairingOffer)
        let payload = try PairingPayload.decodeURI(offer.qrURI, nowUnixSeconds: Int64(Date().timeIntervalSince1970))
        #expect(offer.mode == .qrCode)
        #expect(payload.endpoints == ["lan://192.168.1.42:\(port)", "ts://studio-vetro.tail1a2b3.ts.net"])
        #expect(payload.stableNodeID == "nStudio1CNTRL")
        #expect(payload.signerLoginName == "owner@example.com")
        await controller.stopHosting()
    }

    @Test("Tailscale peer uses the tailnet capture profile, probe leaves badge off, and policy tightens live")
    func tailscaleSessionUsesTailscaleProfileAndRespectsPolicyTightening() async throws {
        let hostKey = NoisePrivateKey()
        let recordedConfigs = Mutex<[VideoEncoderConfiguration]>([])
        let controller = try makeTailscaleCaptureController(hostKey: hostKey) { config in
            recordedConfigs.withLock { $0.append(config) }
        }

        try await controller.startHosting(port: 0)
        let clientKey = NoisePrivateKey()
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        do {
            let relayPort = try #require(await controller.tailnetRelayServer?.boundPort)
            let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")

            _ = try await client.pair(
                host: "127.0.0.1",
                port: relayPort,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: offer.ticket.preSharedKey,
                clientName: "Alex iPhone"
            )
            try await waitUntilMain { controller.isSharingBadgeVisible }
            #expect(controller.activeTransportKind == .tailscaleDirect)
            try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
            try await waitUntilMain { controller.isCaptureActive }
            let lastTargetBitrate = recordedConfigs.withLock { $0.last?.targetBitrateBps }
            #expect(lastTargetBitrate == TransportProfile.tailnet.initialBitrateBps)

            let keyDown = try SurfaceInput(
                surfaceRevision: 1,
                event: .key(scancode: 6, isDown: true, modifiers: [.command])
            ).encode()
            try await client.sendFrame(WireFrame(channel: .input, payload: keyDown))
            try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

            await controller.setTailscalePeerPolicy(.allowedLogins(["other@example.com"]))
            try await waitUntilMain { !controller.isSharingBadgeVisible }
            try await waitUntilMain { await controller.inputEngine.hasHeldInputs == false }
            await client.close()

            await controller.setTailscalePeerPolicy(.allowedLogins(["alex@example.com"]))
            let engine = ConnectionCheckEngine(
                clientStaticKey: clientKey,
                tailnetDialEndpoint: { _ in QuicDialEndpoint(host: "127.0.0.1", port: relayPort) }
            )
            let probeResult = try await engine.diagnoseRoute(
                .tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")),
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 2.0
            )
            #expect(probeResult.status.isReachable)
            #expect(controller.isSharingBadgeVisible == false)
            #expect(controller.isCaptureActive == false)
            await controller.stopHosting()
        } catch {
            await client.close()
            await controller.stopHosting()
            throw error
        }
    }

    @Test("Host allows only its signer by default, and the opt-in parses logins and tags and updates the live server")
    func hostTailscalePolicyDraftUpdatesLivePolicy() async throws {
        let controller = try makeHostFixture(accessibilityTrusted: true).controller
        try await controller.startHosting(port: 0)
        #expect(controller.tailscalePeerPolicy == nil)
        #expect(controller.allowsOtherTailnetPeers == false)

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
        #expect(controller.allowsOtherTailnetPeers == true)
        #expect(controller.tailscalePolicyMode == .allowedLogins)
        #expect(controller.tailscalePeerPolicy == nil)

        await controller.selectTailscalePolicyMode(.allowedTags)
        #expect(controller.allowsOtherTailnetPeers == true)
        #expect(controller.tailscalePolicyMode == .allowedTags)
        #expect(controller.tailscalePeerPolicy == nil)

        controller.tailscalePolicyFilterText = " , , "
        #expect(controller.canApplyTailscalePeerPolicyDraft == false)
        await controller.applyTailscalePeerPolicyDraft(mode: .allowedLogins, filterText: " , , ")
        #expect(controller.tailscalePeerPolicy == nil)
        await controller.applyTailscalePeerPolicyDraft(mode: .allowedTags, filterText: ",,,")
        #expect(controller.tailscalePeerPolicy == nil)
        controller.tailscalePolicyFilterText = " , tag:personal , "
        #expect(controller.canApplyTailscalePeerPolicyDraft == true)

        await controller.setAllowsOtherTailnetPeers(false)
        #expect(controller.tailscalePeerPolicy == nil)
        #expect(controller.allowsOtherTailnetPeers == false)
        await controller.stopHosting()
    }
}

@MainActor
private func makeTailscaleCaptureController(
    hostKey: NoisePrivateKey,
    onEncoderConfig: @escaping @Sendable (VideoEncoderConfiguration) -> Void
) throws -> HostSessionController {
    let driver = try HostFakeTailnetDriver(
        status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf())),
        relaySources: everyHostLoopbackPort(from: "100.80.12.10"),
        whoisByAddress: [
            "100.80.12.10": .success(
                TailscalePeerIdentity(nodeID: "CLIENTNODE1", loginName: "alex@example.com", isOnline: true)
            )
        ]
    )
    let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
    return try HostSessionController(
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
        hostTailnet: makeFakeHostTailnet(driver: driver),
        tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true),
        tailscalePeerPolicy: .anyOnlineTailnetPeer
    )
}
