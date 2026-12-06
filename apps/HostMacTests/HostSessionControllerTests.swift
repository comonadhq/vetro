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
        let fixture = try makeHostFixture(accessibilityTrusted: true)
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
        try await waitUntilMain { controller.activeSessionWelcomeSent && controller.isCaptureActive }

        let buffer = try makeTestPixelBuffer(width: 640, height: 360)
        await fixture.captureSource.emit(buffer, timestampUs: 100_000)
        let videoFrame = try await client.receiveFrame()
        #expect(videoFrame.channel == .video)
        let packet = try VideoFramePacket.decode(videoFrame.payload)
        #expect(packet.isKeyframe)
        #expect(packet.codec == .hevc)

        let keyDownPayload = try SurfaceInput(
            surfaceRevision: 1,
            event: .key(scancode: 6, isDown: true, modifiers: [.command])
        ).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: keyDownPayload))
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        await controller.setViewOnly(true)
        #expect(controller.isViewOnly)
        #expect(await controller.inputEngine.hasHeldInputs == false)
        #expect(badgeEvents.last?.0 == true && badgeEvents.last?.1 == true)

        let countBeforeBlockedInput = fixture.injector.count()
        let blockedMove = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5))
            .encode()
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
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings()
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
            return controller.activePairingOffer?.pendingManualCode?.code == expected
        }
        let approvedAttempt = try #require(controller.activePairingOffer?.pendingManualCode?.attemptID)
        controller.approveManualSAS(attemptID: approvedAttempt)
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

        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            inputInjector: injector,
            accessibilityChecker: accessChecker,
            screenRecordingChecker: screenChecker,
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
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

        let blockedKey = try SurfaceInput(
            surfaceRevision: 1,
            event: .key(scancode: 0, isDown: true, modifiers: [])
        ).encode()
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

    @Test("A permission that is off shows Not Allowed, and one that is on shows Allowed")
    func permissionStateWordFollowsTheLastCheck() async throws {
        let controller = try makeHostFixture(accessibilityTrusted: false).controller

        await controller.recheckPermissions()

        #expect(HostPermission.allCases.map(controller.permissionStateWord) == ["Allowed", "Not Allowed"])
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
