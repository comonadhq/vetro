import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("HostMac Policy and Startup Concurrency Tests")
@MainActor
struct HostSessionConcurrencyTests {
    @Test("Overlapping view-only toggles keep QUIC and InputEngine aligned with final interactive state")
    func overlappingViewOnlyTogglesPreserveFinalInteractiveState() async throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 1)
        let injector = GatedKeyReleaseInjector()
        let hostKey = NoisePrivateKey()
        let controller = HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: injector,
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
            clientName: "Toggle iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Toggle iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }
        let sessionID = try #require(controller.activeSessionID)

        let keyDown = try InputEvent.key(scancode: 6, isDown: true, modifiers: []).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: keyDown))
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        injector.armNextKeyUpGate()
        let enableTask = Task { @MainActor in await controller.setViewOnly(true) }
        #expect(await Task.detached { injector.waitForKeyUpReleaseEntry(timeout: .now() + 2) }.value)

        let disableTask = Task { @MainActor in await controller.setViewOnly(false) }
        try await Task.sleep(for: .milliseconds(30))
        injector.releaseGate()
        await enableTask.value
        await disableTask.value

        #expect(controller.isViewOnly == false)
        let phase = await controller.server?.sessionPhase(for: sessionID)
        #expect(isSessionInputEnabled(phase))
        let controlReply = try await client.receiveFrame()
        #expect(try ControlMessage.decode(controlReply.payload) == .setInputEnabled(true))

        let move = try InputEvent.pointerMove(normalizedX: 0.25, normalizedY: 0.5).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: move))
        try await waitUntilMain { injector.hasMouseMoveAction() }

        await client.close()
        await controller.stopHosting()
    }

    @Test("Capture startup failure advertises input disabled in welcome and disables QUIC session input")
    func captureFailureAdvertisesInputDisabledAndSyncsQUIC() async throws {
        let captureSource = StubDisplayCaptureSource(
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 1)],
            startFailure: .screenRecordingPermissionDenied
        )
        let injector = StubHIDInjector()
        let hostKey = NoisePrivateKey()
        let controller = HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: false)
        )
        let (client, sessionID) = try await pairInteractiveClient(
            controller: controller,
            hostKey: hostKey,
            clientName: "NoCapture iPhone"
        )

        let welcomeInputEnabled = try await sendHelloAndAwaitWelcome(
            on: client,
            deviceName: "NoCapture iPhone",
            supportsHEVC: true
        )
        #expect(welcomeInputEnabled == false)
        #expect(controller.isCaptureActive == false)
        #expect(await isSessionInputEnabled(controller.server?.sessionPhase(for: sessionID)) == false)

        await controller.setViewOnly(true)
        await controller.setViewOnly(false)
        #expect(await isSessionInputEnabled(controller.server?.sessionPhase(for: sessionID)) == false)
        _ = try await client.receiveFrame()
        let secondUpdate = try await client.receiveFrame()
        #expect(try ControlMessage.decode(secondUpdate.payload) == .setInputEnabled(false))

        await captureSource.setStartFailure(nil)
        #expect(try await sendHelloAndAwaitWelcome(on: client, deviceName: "NoCapture iPhone", supportsHEVC: true))
        #expect(controller.isCaptureActive)
        #expect(await isSessionInputEnabled(controller.server?.sessionPhase(for: sessionID)))

        let move = try InputEvent.pointerMove(normalizedX: 0.5, normalizedY: 0.5).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: move))
        try await waitUntilMain { injector.hasMouseMoveAction() }

        await client.close()
        await controller.stopHosting()
    }

    private func pairInteractiveClient(
        controller: HostSessionController,
        hostKey: NoisePrivateKey,
        clientName: String
    ) async throws -> (ClientQuicTransport, UUID) {
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: clientName
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        return try (client, #require(controller.activeSessionID))
    }

    private func isSessionInputEnabled(_ phase: SessionPhase?) -> Bool {
        if case let .active(_, inputEnabled, _) = phase {
            return inputEnabled
        }
        return false
    }
}
