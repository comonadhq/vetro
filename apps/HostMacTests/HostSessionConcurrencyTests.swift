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
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: injector,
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
            clientName: "Toggle iPhone"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await sendHelloAndAwaitWelcome(on: client, deviceName: "Toggle iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.isCaptureActive }
        let sessionID = try #require(controller.activeSessionID)

        let keyDown = try SurfaceInput(surfaceRevision: 1, event: .key(scancode: 6, isDown: true, modifiers: []))
            .encode()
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

        let move = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.25, normalizedY: 0.5))
        try await client.sendFrame(WireFrame(channel: .input, payload: move.encode()))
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
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            encoderFactory: instantEncoder,
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: false),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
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
        #expect(try await receiveControlMessages(1, on: client) == [.inputBlock(.screenRecordingMissing)])
        #expect(welcomeInputEnabled == false)
        #expect(controller.isCaptureActive == false)
        #expect(await isSessionInputEnabled(controller.server?.sessionPhase(for: sessionID)) == false)
        await controller.setViewOnly(true)
        await controller.setViewOnly(false)
        #expect(await isSessionInputEnabled(controller.server?.sessionPhase(for: sessionID)) == false)
        #expect(try await receiveControlMessages(2, on: client) == [.setInputEnabled(false), .setInputEnabled(false)])

        await captureSource.setStartFailure(nil)
        let selectPayload = try ControlMessage.selectDisplay(requestID: UUID(), displayID: 1).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: selectPayload))
        guard case let .surfaceChanged(recoveredOutcome) = try await ControlMessage
            .decode(client.receiveFrame().payload) else {
            Issue.record("Expected surfaceChanged after selectDisplay recovery")
            return
        }
        #expect(try await receiveControlMessages(2, on: client) == [.setInputEnabled(true), .inputBlock(nil)])
        let activeRevision = recoveredOutcome.surfaceRevision
        #expect(activeRevision > 0)
        #expect(controller.isCaptureActive)
        #expect(await isSessionInputEnabled(controller.server?.sessionPhase(for: sessionID)))

        let move = try SurfaceInput(
            surfaceRevision: activeRevision,
            event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)
        ).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: move))
        try await waitUntilMain { injector.hasMouseMoveAction() }

        await client.close()
        await controller.stopHosting()
    }

    @Test("Restoring Accessibility while loss update awaits InputEngine still notifies client view-only")
    func accessibilityRestoreDuringLossWaitNotifiesClientViewOnly() async throws {
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(
                displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 1)]
            ),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: accessChecker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        let (client, sessionID) = try await pairInteractiveClient(
            controller: controller,
            hostKey: hostKey,
            clientName: "TCC iPhone"
        )
        #expect(try await sendHelloAndAwaitWelcome(on: client, deviceName: "TCC iPhone", supportsHEVC: true))

        let keyDown = try SurfaceInput(surfaceRevision: 1, event: .key(scancode: 6, isDown: true, modifiers: []))
            .encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: keyDown))
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        let checkNumberInsideInputEngine = accessChecker.checkCount() + 2
        accessChecker.armGate(onCheckNumber: checkNumberInsideInputEngine)
        accessChecker.setTrusted(false)
        let lossTask = Task { @MainActor in await controller.recheckPermissions() }
        #expect(await Task.detached { accessChecker.waitForGateEntry(timeout: .now() + 2) }.value)

        accessChecker.setTrusted(true)
        let restoreTask = Task { @MainActor in await controller.recheckPermissions() }
        try await Task.sleep(for: .milliseconds(30))
        accessChecker.releaseGate()
        await lossTask.value
        await restoreTask.value

        #expect(controller.isViewOnly)
        #expect(controller.isForcedViewOnly == false)
        #expect(await isSessionInputEnabled(controller.server?.sessionPhase(for: sessionID)) == false)
        let update = try #require(await receiveFrameWithTimeout(on: client))
        #expect(try ControlMessage.decode(update.payload) == .setInputEnabled(false))

        await client.close()
        await controller.stopHosting()
    }

    @Test("View-only toggle during hello capture startup never precedes welcome and updates welcome state")
    func viewOnlyToggleDuringHelloStartupNeverPrecedesWelcome() async throws {
        let captureSource = StubDisplayCaptureSource(
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 1)]
        )
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        let (client, sessionID) = try await pairInteractiveClient(
            controller: controller,
            hostKey: hostKey,
            clientName: "StartupToggle iPhone"
        )

        await captureSource.armNextStartCaptureGate()
        let helloTask = Task {
            try await sendHelloAndAwaitWelcome(on: client, deviceName: "StartupToggle iPhone", supportsHEVC: true)
        }
        try await waitUntilMain { await captureSource.isWaitingInStartCapture }

        await controller.setViewOnly(true)
        await captureSource.releaseStartCaptureGate()

        let welcomeInputEnabled = try await helloTask.value
        #expect(welcomeInputEnabled == false)
        #expect(await isSessionInputEnabled(controller.server?.sessionPhase(for: sessionID)) == false)
        #expect(try await receiveControlMessages(1, on: client) == [.inputBlock(.viewOnly)])
        #expect(await receiveFrameWithTimeout(on: client, timeout: .milliseconds(40)) == nil)
        await client.close()
        await controller.stopHosting()
    }

    @Test("Starting a Cloudflare tunnel while stopHosting is tearing down fails closed")
    func tunnelStartDuringStopHostingIsRejectedImmediately() async throws {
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
        #expect(controller.isHosting == false)

        await #expect(throws: NetworkAdapterError.connectionClosed) {
            _ = try await controller.startCloudflareNamedTunnel(
                hostname: "leaked.example.com",
                tunnelToken: sampleTunnelToken("leak"),
                loopbackPort: 0
            )
        }
        await gate.release()
        await stopTask.value
        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.dualWebSocketServer == nil)
        #expect(runner.launches.count == 1)
    }

    @Test("Displaced Quick Tunnel connected handler still stops predecessor capture")
    func displacedQuickTunnelConnectedHandlerStopsPredecessorCapture() async throws {
        let clockGate = HostSyncClockGate()
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://cap-fox.trycloudflare.com"])
        let supervisor = makeStubCloudflaredSupervisor(
            runner: runner,
            clock: { clockGate.tick() },
            pollIntervalSeconds: 60.0
        )
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(
                displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)]
            ),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            cloudflaredSupervisor: supervisor,
            clock: { 1_800_000_000 }
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)

        let predecessor = makeConcurrencyPeerSession(peerID: "pred-lan", transport: .localNetwork)
        let quick = makeConcurrencyPeerSession(peerID: "mid-quick", transport: .cloudflareQuickTunnel)
        let replacement = makeConcurrencyPeerSession(peerID: "final-lan", transport: .localNetwork)

        await controller.handleSessionEvent(.connected(predecessor))
        _ = try await controller.captureCoordinator.start(
            ownerID: predecessor.sessionID,
            displayID: nil,
            codec: .h264,
            profile: .localNetwork,
            onEncodedPacket: { _ in }
        )
        #expect(await controller.captureCoordinator.isCapturing)

        clockGate.armOnce()
        let quickTask = Task { @MainActor in await controller.handleSessionEvent(.connected(quick)) }
        let entered = await Task.detached { clockGate.waitUntilEntered(timeout: Date().addingTimeInterval(2)) }.value
        #expect(entered)

        await controller.handleSessionEvent(.connected(replacement))
        clockGate.release()
        await quickTask.value

        #expect(controller.activeSessionID == replacement.sessionID)
        #expect(await controller.captureCoordinator.isCapturing == false)
    }
}

private extension HostSessionConcurrencyTests {
    func makeConcurrencyPeerSession(peerID: String, transport: PeerTransportKind) -> AuthenticatedPeerSession {
        AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: peerID,
            peerPublicKey: NoisePrivateKey().publicKey,
            shortAuthenticationString: "123-456",
            wasNewlyPaired: false,
            sessionState: SessionStateMachine(),
            transportKind: transport
        )
    }

    func isSessionInputEnabled(_ phase: SessionPhase?) -> Bool {
        if case let .active(_, inputEnabled, _) = phase {
            return inputEnabled
        }
        return false
    }
}

@MainActor
func pairInteractiveClient(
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

@Suite("HostMac Welcome Gate and Keyframe Tests")
@MainActor
struct HostWelcomeGateTests {
    @Test("Failed welcome blocks display selection and input [control:host-welcome-required]")
    func failedWelcomeEncodingStopsCaptureAndBlocksVideo() async throws {
        let tooManyDisplays = (1 ... 17).map { index in
            DisplayDescriptor(id: UInt32(index), name: "Display \(index)", width: 640, height: 360, scaleFactor: 1)
        }
        let captureSource = StubDisplayCaptureSource(displays: tooManyDisplays)
        let injector = StubHIDInjector()
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            encoderFactory: instantEncoder,
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            displayVendorNumber: { _ in 0 },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        let (client, sessionID) = try await pairInteractiveClient(
            controller: controller,
            hostKey: hostKey,
            clientName: "ManyDisplay iPhone"
        )
        let hello = HelloPayload(deviceName: "ManyDisplay iPhone", supportsHEVC: true)
        try await client.sendFrame(WireFrame(channel: .control, payload: ControlMessage.hello(hello).encode()))
        try await waitUntilMain { controller.lastErrorMessage != nil || controller.activeSessionWelcomeSent }

        try await sendRequestsAfterFailedWelcome(on: client)
        let response = try #require(await receiveFrameWithTimeout(on: client))
        #expect(try ControlMessage.decode(response.payload) == .pong(timestampMs: 42))

        let buffer = try makeTestPixelBuffer(width: 640, height: 360)
        await captureSource.emit(buffer, timestampUs: 100_000)

        #expect(injector.recordedActions().isEmpty)
        #expect(controller.isCaptureActive == false)
        #expect(controller.activeSessionWelcomeSent == false)
        #expect(controller.lastErrorMessage != nil)
        let phase = await controller.server?.sessionPhase(for: sessionID)
        if case let .active(_, inputEnabled, _) = phase {
            #expect(inputEnabled == false)
        } else {
            Issue.record("Expected active QUIC session phase, got \(String(describing: phase))")
        }
        #expect(await receiveFrameWithTimeout(on: client, timeout: .milliseconds(50)) == nil)

        await client.close()
        await controller.stopHosting()
    }

    private func sendRequestsAfterFailedWelcome(on client: ClientQuicTransport) async throws {
        let controls: [ControlMessage] = [
            .selectDisplay(requestID: UUID(), displayID: 1),
            .listWindows(requestID: UUID()),
            .focusWindow(requestID: UUID(), identity: nil),
            .configureVirtualDisplay(requestID: UUID(), request: nil)
        ]
        for control in controls {
            try await client.sendFrame(WireFrame(channel: .control, payload: control.encode()))
        }
        let cancel = BulkFrame.cancel(FileTransferID(UUID()), .cancelledByClient)
        try await client.sendFrame(WireFrame(channel: .bulk, payload: cancel.encode()))
        let move = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5))
        try await client.sendFrame(WireFrame(channel: .input, payload: move.encode()))
        let ping = try ControlMessage.ping(timestampMs: 42).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: ping))
    }

    @Test("Welcome video gate drops post-welcome delta frames until a keyframe arrives")
    func welcomeGateDropsDeltaFramesUntilFirstPostWelcomeKeyframe() async throws {
        let captureSource = StubDisplayCaptureSource(
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 1)]
        )
        let encoder = ScriptedKeyframeEncoder(keyframeFlags: [false, true, false])
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureSource,
            encoderFactory: { _ in encoder },
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        let (client, _) = try await pairInteractiveClient(
            controller: controller,
            hostKey: hostKey,
            clientName: "Keyframe iPhone"
        )
        #expect(try await sendHelloAndAwaitWelcome(on: client, deviceName: "Keyframe iPhone", supportsHEVC: true))
        try await waitUntilMain { controller.activeSessionWelcomeSent }

        let buffer = try makeTestPixelBuffer(width: 640, height: 360)
        await captureSource.emit(buffer, timestampUs: 100)
        try await waitUntilMain { await controller.captureCoordinator.encodedFrameCount == 1 }
        await captureSource.emit(buffer, timestampUs: 200)
        try await waitUntilMain { await controller.captureCoordinator.encodedFrameCount == 2 }
        await captureSource.emit(buffer, timestampUs: 300)
        try await waitUntilMain { await controller.captureCoordinator.encodedFrameCount == 3 }

        let firstVideo = try #require(await receiveFrameWithTimeout(on: client, timeout: .seconds(2)))
        let firstPacket = try VideoFramePacket.decode(firstVideo.payload)
        #expect(firstPacket.isKeyframe)
        #expect(firstPacket.timestampUs == 200)

        let secondVideo = try #require(await receiveFrameWithTimeout(on: client, timeout: .seconds(2)))
        let secondPacket = try VideoFramePacket.decode(secondVideo.payload)
        #expect(secondPacket.isKeyframe == false)
        #expect(secondPacket.timestampUs == 300)

        let gate = WelcomeFrameGate()
        #expect(gate.shouldForwardPacket(isKeyframe: true) == false)
        #expect(gate.markWelcomeSent())
        #expect(gate.shouldForwardPacket(isKeyframe: false) == false)
        #expect(gate.shouldForwardPacket(isKeyframe: true))
        #expect(gate.shouldForwardPacket(isKeyframe: false))

        await client.close()
        await controller.stopHosting()
    }
}
