import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("HostMac Session Edge and Regression Tests")
@MainActor
struct HostSessionEdgeTests {
    @Test("Offset displays map pointer coordinates using DisplayBounds origin on startup and display switch")
    func offsetDisplayBoundsUsedForStartupAndDisplaySwitch() async throws {
        let primary = DisplayDescriptor(id: 10, name: "Primary", width: 640, height: 360, scaleFactor: 1)
        let secondary = DisplayDescriptor(id: 20, name: "Offset", width: 640, height: 360, scaleFactor: 1)
        let injector = StubHIDInjector()
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [primary, secondary]),
            encoderFactory: instantEncoder,
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { displayID in
                displayID == 20
                    ? DisplayBounds(originX: 1920, originY: -200, width: 1000, height: 500)
                    : DisplayBounds(originX: 100, originY: 50, width: 800, height: 400)
            },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: #require(controller.listeningPort),
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Offset iPad"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Offset iPad", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }

        let move1 = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5))
            .encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: move1))
        try await waitUntilMain { injector.recordedActions().contains(.mouseMove(x: 500, y: 250)) }

        let switchPayload = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 20).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: switchPayload))
        try await waitUntilMain { await controller.captureCoordinator.activeDisplay?.id == 20 }
        let switchRevision = try await awaitNextSurfaceRevision(on: client)
        #expect(switchRevision >= 2)
        let move2 = try SurfaceInput(
            surfaceRevision: switchRevision,
            event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)
        ).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: move2))
        try await waitUntilMain { injector.recordedActions().contains(.mouseMove(x: 2420, y: 50)) }

        await client.close()
        await controller.stopHosting()
    }

    @Test("Disconnecting or replacing a manual pairing offer resolves SAS and frees handshake slot")
    func manualSASResolvesOnDisconnectAndOfferReplacement() async throws {
        let fixture = try makeHostFixture(accessibilityTrusted: true)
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
        try await waitUntilMain { controller.activePairingOffer?.pendingManualCode != nil }

        await abandonedClient.close()
        _ = await abandonedTask.result
        try await waitUntilMain { controller.activePairingOffer?.pendingManualCode == nil }

        let replacementOffer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        #expect(replacementOffer.pendingManualCode == nil)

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
        let controller = try HostSessionController(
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
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: #require(controller.listeningPort),
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "H264 iPad"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        #expect(requestedCodecs.withLock { $0 }.isEmpty)

        try await sendHelloAndAwaitWelcome(on: client, deviceName: "H264 iPad", supportsHEVC: false)
        try await waitUntilMain { controller.activeSessionWelcomeSent && controller.isCaptureActive }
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
        let lanController = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "192.168.1.42" },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await lanController.startHosting(port: 0)
        let port = try #require(lanController.listeningPort)
        let qrOffer = try await lanController.beginPairing(mode: .qrCode)
        let payload = try PairingPayload.decodeURI(qrOffer.qrURI, nowUnixSeconds: Int64(Date().timeIntervalSince1970))
        #expect(qrOffer.manualHostAddress == "192.168.1.42")
        #expect(payload.endpoints == ["lan://192.168.1.42:\(port)"])
        await lanController.stopHosting()

        let offlineController = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { nil },
            tailnetSettings: makeIsolatedHostTailnetSettings()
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
        let controller = try HostSessionController(
            identityStore: identityStore,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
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

    @Test("Replacement connecting while prior disconnect awaits capture stop keeps its badge and state")
    func replacementConnectingDuringPriorDisconnectStopRetainsSessionAndBadge() async throws {
        let fixture = try makeHostFixture(accessibilityTrusted: true)
        let controller = fixture.controller
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")

        let clientKey = NoisePrivateKey()
        let firstClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await firstClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: fixture.hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Reconnect iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await sendHelloAndAwaitWelcome(on: firstClient, deviceName: "Reconnect iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }
        let firstSessionID = try #require(controller.activeSessionID)

        await fixture.captureSource.armNextStopCaptureGate()
        await firstClient.close()
        try await waitUntilMain { await fixture.captureSource.isWaitingInStopCapture }

        let replacementClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await replacementClient.connect(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: fixture.hostKey.publicKey
        )
        try await waitUntilMain {
            controller.isSharingBadgeVisible && controller.activeSessionID != nil
                && controller.activeSessionID != firstSessionID
        }
        let replacementSessionID = try #require(controller.activeSessionID)

        await fixture.captureSource.releaseStopCaptureGate()
        try await Task.sleep(for: .milliseconds(30))
        #expect(controller.activeSessionID == replacementSessionID)
        #expect(controller.isSharingBadgeVisible)

        await replacementClient.close()
        await controller.stopHosting()
    }
}

extension HostSessionEdgeTests {
    @Test("Early input ends the Session and a negotiated reconnect accepts input")
    func earlyInputDisconnectsUntilNegotiatedReconnect() async throws {
        let offsetDisplay = DisplayDescriptor(id: 30, name: "Studio", width: 640, height: 360, scaleFactor: 1)
        let injector = StubHIDInjector()
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [offsetDisplay]),
            encoderFactory: instantEncoder,
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in
                DisplayBounds(originX: 1920, originY: 100, width: 1000, height: 500)
            },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")

        let clientKey = NoisePrivateKey()
        let earlyClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await earlyClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "EarlyInput iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }

        let move = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5))
            .encode()
        try await earlyClient.sendFrame(WireFrame(channel: .input, payload: move))
        try await waitUntilMain { controller.activeSessionID == nil }
        #expect(controller.isCaptureActive == false)
        #expect(injector.recordedActions().isEmpty)

        await earlyClient.close()
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "EarlyInput iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }

        try await client.sendFrame(WireFrame(channel: .input, payload: move))
        try await waitUntilMain { injector.recordedActions() == [.mouseMove(x: 2420, y: 350)] }

        await client.close()
        await controller.stopHosting()
    }

    @Test("Restarting hosting during stopHosting waits for teardown so new QUIC listener stays live")
    func restartDuringStopHostingKeepsNewQUICListenerAlive() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "old.example.com",
            tunnelToken: sampleTunnelToken("old"),
            loopbackPort: 0
        )
        let oldHandle = try await runner.waitForLastHandle()
        let gate = HostTestPauseGate()
        oldHandle.setTerminateHook { await gate.pauseOnce() }

        let stopTask = Task { @MainActor in await controller.stopHosting() }
        await gate.waitUntilPaused()

        let restartTask = Task { @MainActor in try await controller.startHosting(port: 0) }
        try await Task.sleep(for: .milliseconds(50))
        await gate.release()
        await stopTask.value
        try await restartTask.value

        #expect(controller.isHosting)
        let restartedPort = try #require(controller.listeningPort)
        let hostKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        _ = try await client.pair(
            host: "127.0.0.1",
            port: restartedPort,
            hostPublicKey: hostKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Restart iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        await controller.stopHosting()
    }

    @Test("In-flight pairing request stopped during shutdown never publishes a stale offer")
    func inFlightPairingStoppedDuringShutdownNeverPublishesOffer() async throws {
        let gate = HostTestPauseGate()
        let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: []),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { "192.168.1.50" },
            hostTailnet: makeFakeHostTailnet(driver: driver),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        await driver.pauseNextStatusRead(on: gate)

        let pairTask = Task { @MainActor in
            try await controller.beginPairing(mode: .qrCode)
        }
        await gate.waitUntilPaused()
        await controller.stopHosting()
        await gate.release()

        await #expect(throws: NetworkAdapterError.connectionClosed) {
            _ = try await pairTask.value
        }
        #expect(controller.activePairingOffer == nil)
    }

    @Test("Tunnel teardown awaiting endSession preserves a replacement LAN session")
    func tunnelTeardownPreservesReplacementLANSession() async throws {
        let injector = GatedKeyReleaseInjector()
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: []),
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            cloudflaredSupervisor: makeStubCloudflaredSupervisor(runner: runner),
            clock: { 1_800_000_000 }
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "teardown.example.com",
            tunnelToken: sampleTunnelToken("teardown"),
            loopbackPort: 0
        )
        let cfSession = makeEdgePeerSession(peerID: "cf-peer", sas: "111-111", transport: .cloudflareNamedTunnel)
        let lanSession = makeEdgePeerSession(peerID: "lan-peer", sas: "222-222", transport: .localNetwork)
        await controller.handleSessionEvent(.connected(cfSession))
        await controller.inputEngine.setInputEnabled(true, forSession: cfSession.sessionID)
        try await controller.inputEngine.handleInput(
            .key(scancode: 6, isDown: true, modifiers: []),
            sessionID: cfSession.sessionID,
            sessionPhase: .active(peerID: "cf-peer", inputEnabled: true, activeDisplayID: 1)
        )

        injector.armNextKeyUpGate()
        let stopTask = Task { @MainActor in await controller.stopCloudflareTunnel() }
        let paused = await Task.detached { injector.waitForKeyUpReleaseEntry(timeout: .now() + 2) }.value
        #expect(paused)

        let lanConnectTask = Task { @MainActor in await controller.handleSessionEvent(.connected(lanSession)) }
        try await waitUntilMain { controller.activeSessionID == lanSession.sessionID }
        injector.releaseGate()
        await stopTask.value
        await lanConnectTask.value

        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.cloudflareState.statusSummary == "Off")
        #expect(controller.activeSessionID == lanSession.sessionID)
        #expect(controller.activeTransportKind == .localNetwork)
        #expect(controller.isSharingBadgeVisible)
    }
}

private func makeEdgePeerSession(
    peerID: String,
    sas: String,
    transport: PeerTransportKind
) -> AuthenticatedPeerSession {
    AuthenticatedPeerSession(
        sessionID: UUID(),
        peerID: peerID,
        peerPublicKey: NoisePrivateKey().publicKey,
        shortAuthenticationString: sas,
        wasNewlyPaired: false,
        sessionState: SessionStateMachine(),
        transportKind: transport
    )
}
