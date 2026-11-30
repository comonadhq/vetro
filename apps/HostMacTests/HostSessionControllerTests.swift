import CapturePipeline
import CoreProtocol
import CoreVideo
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Session Controller, Pairing, Badge, View-Only, and TCC Tests")
@MainActor
struct HostSessionControllerTests {
    @Test("QR Pairing, video, input release on view-only, and revocation work [control:host-ui-pairing-badge]")
    func qrPairingVideoViewOnlyAndRevocationEndToEnd() async throws {
        let fixture = makeHostFixture(accessibilityTrusted: true)
        let controller = fixture.controller
        var badgeEvents: [(Bool, Bool)] = []
        controller.setSharingBadgeObserver { visible, viewOnly in
            badgeEvents.append((visible, viewOnly))
        }

        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let qrImage = try #require(QRCodeRenderer.renderCGImage(from: offer.qrURI))
        #expect(qrImage.width > 0)
        let parsedPayload = try PairingPayload.decodeURI(
            offer.qrURI,
            nowUnixSeconds: Int64(Date().timeIntervalSince1970)
        )
        #expect(parsedPayload.hostPublicKey == fixture.hostKey.publicKey)
        #expect(parsedPayload.preSharedKey == offer.ticket.preSharedKey)

        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: fixture.hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        #expect(controller.pairedPeers.count == 1)
        #expect(controller.isCaptureActive == false)
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }

        let buffer = try makeTestPixelBuffer(width: 640, height: 360)
        await fixture.captureSource.emit(buffer, timestampUs: 100_000)
        let videoFrame = try await client.receiveFrame()
        #expect(videoFrame.channel == .video)
        let packet = try VideoFramePacket.decode(videoFrame.payload)
        #expect(packet.isKeyframe)
        #expect(packet.codec == .hevc)

        let keyDownPayload = try InputEvent.key(scancode: 6, isDown: true, modifiers: [.command]).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: keyDownPayload))
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        await controller.setViewOnly(true)
        #expect(controller.isViewOnly)
        #expect(await controller.inputEngine.hasHeldInputs == false)
        #expect(badgeEvents.last?.0 == true && badgeEvents.last?.1 == true)

        let countBeforeBlockedInput = fixture.injector.count()
        let blockedMove = try InputEvent.pointerMove(normalizedX: 0.5, normalizedY: 0.5).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: blockedMove))
        try await Task.sleep(for: .milliseconds(30))
        #expect(fixture.injector.count() == countBeforeBlockedInput)

        let paired = try #require(controller.pairedPeers.first)
        try await controller.revokePeer(paired)
        #expect(controller.pairedPeers.isEmpty)
        #expect(controller.isSharingBadgeVisible == false)
        #expect(controller.isCaptureActive == false)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Manual Pairing exposes details, verifies matching SAS, and clears badge on stop")
    func manualPairingApprovesSASAndClearsBadgeOnStop() async throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true)
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .manualDetails, advertisedHost: "127.0.0.1")
        #expect(offer.manualPort == port)
        let decodedPublicKey = try NoisePublicKey(rawBytes: NoiseEncoding.decodeBase64URL(offer.manualPublicKey))
        let decodedPSK = try NoisePreSharedKey(rawBytes: NoiseEncoding.decodeBase64URL(offer.manualPreSharedKey))

        let client = ClientQuicTransport()
        let clientProvisionalSAS = Mutex<String?>(nil)
        let pairTask = Task {
            try await client.pair(
                host: offer.manualHostAddress,
                port: offer.manualPort,
                hostPublicKey: decodedPublicKey,
                preSharedKey: decodedPSK,
                clientName: "Manual iPad",
                onProvisionalSAS: { provisionalSAS in
                    clientProvisionalSAS.withLock { $0 = provisionalSAS }
                }
            )
        }
        try await waitUntilMain {
            guard let expected = clientProvisionalSAS.withLock({ $0 }) else {
                return false
            }
            return controller.activePairingOffer?.pendingManualSAS == expected
        }
        controller.approveManualSAS()
        let finalSAS = try await pairTask.value
        #expect(finalSAS.count == 6)
        try await waitUntilMain { controller.isSharingBadgeVisible }

        await controller.stopHosting()
        #expect(controller.isSharingBadgeVisible == false)
        #expect(controller.isHosting == false)
        #expect(controller.isCaptureActive == false)
        await client.close()
    }

    @Test("Missing Accessibility forces view-only, banner, and zero polls [control:host-tcc-forced-viewonly]")
    func missingAccessibilityForcesViewOnlyWithBannerAndZeroBackgroundPolls() async throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let captureSource = StubDisplayCaptureSource(displays: [display])
        let injector = StubHIDInjector()
        let accessChecker = StubAccessibilityChecker(trusted: false)
        let screenChecker = StubScreenRecordingChecker(granted: true)
        let hostKey = NoisePrivateKey()

        let controller = HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            inputInjector: injector,
            accessibilityChecker: accessChecker,
            screenRecordingChecker: screenChecker
        )

        try await controller.startHosting(port: 0)
        #expect(controller.isForcedViewOnly)
        #expect(controller.isViewOnly)
        #expect(controller.accessibilityBannerMessage != nil)
        #expect(accessChecker.checkCount() == 1)

        await controller.setViewOnly(false)
        #expect(controller.isViewOnly)

        try await Task.sleep(for: .milliseconds(40))
        #expect(accessChecker.checkCount() == 1)

        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "ViewOnly iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "ViewOnly iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }

        let blockedKey = try InputEvent.key(scancode: 0, isDown: true, modifiers: []).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: blockedKey))
        try await Task.sleep(for: .milliseconds(30))
        #expect(injector.count() == 0)
        #expect(accessChecker.checkCount() == 1)

        accessChecker.setTrusted(true)
        await controller.recheckPermissions()
        #expect(controller.isForcedViewOnly == false)
        #expect(controller.accessibilityBannerMessage == nil)
        #expect(accessChecker.checkCount() == 2)

        await controller.stopHosting()
        #expect(controller.isSharingBadgeVisible == false)
        await client.close()
    }

    @Test("HostIdentityStore persists and reloads the same static X25519 key")
    func hostIdentityStorePersistsStaticKey() throws {
        let backend = StubIdentityKeychainBackend()
        let store = HostIdentityStore(backend: backend)
        let first = try store.loadOrCreateStaticKey()
        let second = try store.loadOrCreateStaticKey()
        #expect(first.publicKey == second.publicKey)
    }
}

@Suite("HostMac Session Edge and Regression Tests")
@MainActor
struct HostSessionEdgeTests {
    @Test("Offset displays map pointer coordinates using DisplayBounds origin on startup and display switch")
    func offsetDisplayBoundsUsedForStartupAndDisplaySwitch() async throws {
        let primary = DisplayDescriptor(id: 10, name: "Primary", width: 640, height: 360, scaleFactor: 1)
        let secondary = DisplayDescriptor(id: 20, name: "Offset", width: 640, height: 360, scaleFactor: 1)
        let injector = StubHIDInjector()
        let hostKey = NoisePrivateKey()
        let controller = HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [primary, secondary]),
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { displayID in
                displayID == 20
                    ? DisplayBounds(originX: 1920, originY: -200, width: 1000, height: 500)
                    : DisplayBounds(originX: 100, originY: 50, width: 800, height: 400)
            }
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Offset iPad"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Offset iPad", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }

        let move1 = try InputEvent.pointerMove(normalizedX: 0.5, normalizedY: 0.5).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: move1))
        try await waitUntilMain { injector.recordedActions().contains(.mouseMove(x: 500, y: 250)) }

        let switchPayload = try ControlMessage.selectDisplay(displayID: 20).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: switchPayload))
        try await waitUntilMain { await controller.captureCoordinator.activeDisplay?.id == 20 }

        let move2 = try InputEvent.pointerMove(normalizedX: 0.5, normalizedY: 0.5).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: move2))
        try await waitUntilMain { injector.recordedActions().contains(.mouseMove(x: 2420, y: 50)) }

        await client.close()
        await controller.stopHosting()
    }

    @Test("Disconnecting or replacing a manual pairing offer resolves SAS and frees handshake slot")
    func manualSASResolvesOnDisconnectAndOfferReplacement() async throws {
        let fixture = makeHostFixture(accessibilityTrusted: true)
        let controller = fixture.controller
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .manualDetails, advertisedHost: "127.0.0.1")
        let hostPublicKey = try #require(controller.hostPublicKey)

        let abandonedClient = ClientQuicTransport()
        let abandonedTask = Task {
            try await abandonedClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: offer.ticket.preSharedKey,
                clientName: "Abandoned iPad"
            )
        }
        try await waitUntilMain { controller.activePairingOffer?.pendingManualSAS != nil }

        await abandonedClient.close()
        _ = await abandonedTask.result
        try await waitUntilMain { controller.activePairingOffer?.pendingManualSAS == nil }

        let replacementOffer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        #expect(replacementOffer.pendingManualSAS == nil)

        let secondClient = ClientQuicTransport()
        _ = try await secondClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostPublicKey,
            preSharedKey: replacementOffer.ticket.preSharedKey,
            clientName: "Fresh iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        #expect(controller.pairedPeers.count == 1)

        await secondClient.close()
        await controller.stopHosting()
    }

    @Test("H.264-only client starts capture from hello without attempting HEVC setup")
    func h264ClientStartsCaptureFromHelloWhenHEVCUnavailable() async throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let captureSource = StubDisplayCaptureSource(displays: [display])
        let requestedCodecs = Mutex<[VideoCodec]>([])
        let hostKey = NoisePrivateKey()
        let controller = HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            encoderFactory: { config throws(CaptureError) in
                requestedCodecs.withLock { $0.append(config.codec) }
                if config.codec == .hevc {
                    throw .encoderSetupFailed(-1)
                }
                return try VideoToolboxEncoder(configuration: config)
            },
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true)
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "H264 iPad"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        #expect(requestedCodecs.withLock { $0 }.isEmpty)

        try await sendHelloAndAwaitWelcome(on: client, deviceName: "H264 iPad", supportsHEVC: false)
        try await waitUntilMain { controller.isCaptureActive }
        #expect(requestedCodecs.withLock { $0 } == [.h264])

        let buffer = try makeTestPixelBuffer(width: 640, height: 360)
        await captureSource.emit(buffer, timestampUs: 100_000)
        let videoFrame = try await client.receiveFrame()
        let packet = try VideoFramePacket.decode(videoFrame.payload)
        #expect(packet.codec == .h264)
        #expect(packet.isKeyframe)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Pairing buttons advertise reachable LAN IPv4 address and reject loopback-only hosts")
    func pairingAdvertisesReachableLANAddressInsteadOfLoopback() async throws {
        let selected = HostNetworkAddressResolver.selectPreferredIPv4(from: [
            InterfaceAddress(interfaceName: "lo0", ipv4Address: "127.0.0.1", isLoopback: true),
            InterfaceAddress(interfaceName: "awdl0", ipv4Address: "169.254.12.3", isLoopback: false),
            InterfaceAddress(interfaceName: "en0", ipv4Address: "192.168.1.42", isLoopback: false)
        ])
        #expect(selected == "192.168.1.42")
        #expect(
            HostNetworkAddressResolver.selectPreferredIPv4(from: [
                InterfaceAddress(interfaceName: "lo0", ipv4Address: "127.0.0.1", isLoopback: true)
            ]) == nil
        )

        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let lanController = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "192.168.1.42" }
        )
        try await lanController.startHosting(port: 0)
        let port = try #require(lanController.listeningPort)
        let qrOffer = try await lanController.beginPairing(mode: .qrCode)
        let payload = try PairingPayload.decodeURI(qrOffer.qrURI, nowUnixSeconds: Int64(Date().timeIntervalSince1970))
        #expect(qrOffer.manualHostAddress == "192.168.1.42")
        #expect(payload.endpoints == ["lan://192.168.1.42:\(port)"])
        await lanController.stopHosting()

        let offlineController = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { nil }
        )
        try await offlineController.startHosting(port: 0)
        await #expect(throws: TransportError.noAvailableRoutes) {
            _ = try await offlineController.beginPairing(mode: .manualDetails)
        }
        await offlineController.stopHosting()
    }

    @Test("Keychain identity error blocks hosting until Start Hosting retries and succeeds")
    func keychainIdentityErrorSurfacesAndRetriesOnStartHosting() async throws {
        let backend = StubIdentityKeychainBackend()
        backend.setFailError(.peerPersistenceFailed("keychain locked"))
        let identityStore = HostIdentityStore(backend: backend)
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = HostSessionController(
            identityStore: identityStore,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true)
        )
        #expect(controller.hostPublicKey == nil)
        #expect(controller.lastErrorMessage != nil)
        await #expect(throws: NetworkAdapterError.peerPersistenceFailed("keychain locked")) {
            try await controller.startHosting(port: 0)
        }
        #expect(controller.isHosting == false)

        backend.setFailError(nil)
        try await controller.startHosting(port: 0)
        #expect(controller.isHosting)
        let loadedKey = try identityStore.loadOrCreateStaticKey()
        #expect(controller.hostPublicKey == loadedKey.publicKey)
        await controller.stopHosting()
    }
}

@MainActor
private func makeHostFixture(accessibilityTrusted: Bool) -> HostTestFixture {
    let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
    let captureSource = StubDisplayCaptureSource(displays: [display])
    let injector = StubHIDInjector()
    let accessChecker = StubAccessibilityChecker(trusted: accessibilityTrusted)
    let hostKey = NoisePrivateKey()
    let controller = HostSessionController(
        hostStaticKey: hostKey,
        hostName: "Studio Mac",
        enableBonjour: false,
        peerStore: InMemoryPeerStore(),
        captureSource: captureSource,
        inputInjector: injector,
        accessibilityChecker: accessChecker,
        screenRecordingChecker: StubScreenRecordingChecker(granted: true)
    )
    return HostTestFixture(
        hostKey: hostKey,
        captureSource: captureSource,
        injector: injector,
        controller: controller
    )
}
