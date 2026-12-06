import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import Synchronization
import Testing
@testable import NetworkAdapters
@testable import VetroHost

private actor RateTrackingEncoder: VideoFrameEncoder {
    private(set) var updatedRates: [(bitrateBps: Int, fps: Int)] = []
    private(set) var keyframeRequestCount = 0
    private var sequence: UInt64 = 0

    func encodeFrame(
        pixelBuffer _: CapturedPixelBuffer,
        presentationTimestampUs: UInt64,
        forceKeyframe: Bool
    ) async throws(CaptureError) -> VideoFramePacket {
        let isKeyframe = forceKeyframe || sequence == 0
        let currentSequence = sequence
        sequence &+= 1
        do {
            return try VideoFramePacket(
                sequence: currentSequence,
                timestampUs: presentationTimestampUs,
                codec: .hevc,
                isKeyframe: isKeyframe,
                width: 640,
                height: 360,
                payload: Data([0x00, 0x00, 0x00, 0x01, isKeyframe ? 0x26 : 0x02])
            )
        } catch {
            throw .streamFailed("\(error)")
        }
    }

    func updateRate(bitrateBps: Int, fps: Int) async throws(CaptureError) {
        updatedRates.append((bitrateBps, fps))
    }

    func requestNextKeyframe() async {
        keyframeRequestCount += 1
    }

    func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
        false
    }

    func invalidate() async {}
}

private final class FlakyReleaseInjector: HIDEventInjector, @unchecked Sendable {
    private struct State {
        var failReleaseCount = 0
        var actions: [InjectedHIDAction] = []
    }

    private let state = Mutex<State>(State())

    func failNextKeyUpReleases(_ count: Int) {
        state.withLock { $0.failReleaseCount = count }
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        try state.withLock { current throws(InputEngineError) in
            if case .key(_, isDown: false, _) = action, current.failReleaseCount > 0 {
                current.failReleaseCount -= 1
                throw .eventCreationFailed("Simulated transient release failure")
            }
            current.actions.append(action)
        }
    }

    func recordedActions() -> [InjectedHIDAction] {
        state.withLock { $0.actions }
    }
}

private struct DualWSSHostFixture {
    let controller: HostSessionController
    let injector: StubHIDInjector
    let hostKey: NoisePrivateKey
    let clientKey: NoisePrivateKey
    let port: UInt16
}

@Suite("HostMac Failover Teardown, Pending Release Flush, and Tunnel Congestion")
@MainActor
struct HostFailoverAndCongestionTests {
    @Test("Abrupt Dual-WSS control drop releases all held keys, modifiers, and buttons")
    func abruptDualWSSDropReleasesAllHeldInputs() async throws {
        let fixture = try await makeDualWSSHost(heartbeatPolicy: .disabled)
        let controller = fixture.controller
        defer { Task { await controller.stopHosting() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: fixture.clientKey, heartbeatPolicy: .disabled)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: fixture.port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: fixture.hostKey.publicKey)
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await completeDualWSSHello(on: client, deviceName: "Abrupt Client")

        try await sendHeldKeyAndMouseDown(on: client)
        try await waitUntilMain {
            let heldKeys = await controller.inputEngine.heldKeyCount
            let heldButtons = await controller.inputEngine.heldMouseButtonCount
            return heldKeys == 1 && heldButtons == 1
        }

        await client.close()
        try await waitUntilMain { controller.activeSessionID == nil }
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs == false }

        #expect(await controller.inputEngine.heldKeyCount == 0)
        #expect(await controller.inputEngine.heldMouseButtonCount == 0)
        #expect(await controller.inputEngine.activeModifiers.isEmpty)
        #expect(controller.isCaptureActive == false)
        #expect(fixture.injector.recordedActions().contains { action in
            if case .key(scancode: 4, isDown: false, _) = action {
                return true
            }
            return false
        })
    }

    @Test("Silent Dual-WSS control blackhole triggers heartbeat teardown and releases held inputs")
    func silentDualWSSBlackholeReleasesHeldInputs() async throws {
        let fastHeartbeat = ControlHeartbeatPolicy(interval: .milliseconds(40), timeout: .milliseconds(120))
        let fixture = try await makeDualWSSHost(heartbeatPolicy: fastHeartbeat)
        let controller = fixture.controller
        defer { Task { await controller.stopHosting() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: fixture.clientKey, heartbeatPolicy: fastHeartbeat)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: fixture.port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: fixture.hostKey.publicKey)
        defer { Task { await client.close() } }
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await completeDualWSSHello(on: client, deviceName: "Blackhole Client")

        try await sendHeldKeyAndMouseDown(on: client)
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        await client.setDropOutboundHeartbeatPongsForTesting(true)
        try await waitUntilMain(timeout: .seconds(2)) { controller.activeSessionID == nil }
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs == false }

        #expect(await controller.inputEngine.heldKeyCount == 0)
        #expect(await controller.inputEngine.heldMouseButtonCount == 0)
        #expect(controller.isCaptureActive == false)
    }

    @Test("Disconnect racing replacement releases once and fences late callbacks [control:fo-host-teardown-races]")
    func disconnectRacingReplacementFencesLateCallbacks() async throws {
        let fixture = try makeHostFixture(accessibilityTrusted: true)
        let controller = fixture.controller
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let arbiter = try #require(controller.sessionArbiter)

        let oldSession = makePeerSession(peerID: "old-peer", transport: .localNetwork)
        let newSession = makePeerSession(peerID: "new-peer", transport: .tailscaleDirect)

        await controller.handleSessionEvent(.connected(oldSession))
        await controller.handleControlMessage(
            .hello(protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "Old", supportsHEVC: true),
            sessionID: oldSession.sessionID,
            on: arbiter
        )
        await controller.inputEngine.setInputEnabled(true, forSession: oldSession.sessionID)
        try await controller.inputEngine.handleInput(
            .key(scancode: 11, isDown: true, modifiers: [.command]),
            sessionID: oldSession.sessionID,
            sessionPhase: .active(peerID: "old-peer", inputEnabled: true, activeDisplayID: 1)
        )
        let releasesBeforeReplacement = await controller.inputEngine.releaseInvocationCount

        await controller.handleSessionEvent(.connected(newSession))
        await controller.handleSessionEvent(
            .disconnected(sessionID: oldSession.sessionID, peerPublicKey: oldSession.peerPublicKey, wasPreempted: true)
        )
        try await controller.handleSessionAction(
            sessionID: oldSession.sessionID,
            action: .acceptInput(SurfaceInput(
                surfaceRevision: 1,
                event: .pointerMove(normalizedX: 0.9, normalizedY: 0.9)
            )),
            on: arbiter
        )

        #expect(controller.activeSessionID == newSession.sessionID)
        #expect(await controller.inputEngine.hasHeldInputs == false)
        #expect(await controller.inputEngine.releaseInvocationCount == releasesBeforeReplacement + 1)
        #expect(fixture.injector.hasMouseMoveAction() == false)
    }

    @Test("Pending releases from revoked Accessibility or injector error flush before replacement input")
    func pendingReleasesFlushBeforeReplacementInput() async throws {
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let injector = FlakyReleaseInjector()
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 1)
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: injector,
            accessibilityChecker: accessChecker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        let first = makePeerSession(peerID: "first", transport: .cloudflareNamedTunnel)
        await controller.handleSessionEvent(.connected(first))
        await controller.inputEngine.setInputEnabled(true, forSession: first.sessionID)
        try await controller.inputEngine.handleInput(
            .key(scancode: 4, isDown: true, modifiers: []),
            sessionID: first.sessionID,
            sessionPhase: .active(peerID: "first", inputEnabled: true, activeDisplayID: 1)
        )

        accessChecker.setTrusted(false)
        await controller.handleSessionEvent(
            .disconnected(sessionID: first.sessionID, peerPublicKey: first.peerPublicKey, wasPreempted: false)
        )
        #expect(await controller.inputEngine.hasPendingReleases)

        injector.failNextKeyUpReleases(1)
        accessChecker.setTrusted(true)
        let second = makePeerSession(peerID: "second", transport: .localNetwork)
        await controller.handleSessionEvent(.connected(second))
        #expect(await controller.inputEngine.hasPendingReleases)

        await controller.inputEngine.setInputEnabled(true, forSession: second.sessionID)
        try await controller.inputEngine.handleInput(
            .pointerMove(normalizedX: 0.4, normalizedY: 0.6),
            sessionID: second.sessionID,
            sessionPhase: .active(peerID: "second", inputEnabled: true, activeDisplayID: 1)
        )

        #expect(await controller.inputEngine.hasPendingReleases == false)
        let actions = injector.recordedActions()
        let keyUpIndex = try #require(actions.firstIndex { action in
            if case .key(scancode: 4, isDown: false, _) = action {
                return true
            }
            return false
        })
        let moveIndex = try #require(actions.firstIndex { action in
            if case .mouseMove = action {
                return true
            }
            return false
        })
        #expect(keyUpIndex < moveIndex)
    }

    @Test("Dual-WSS congestion sampler adapts encoder bitrate from live heartbeat RTT and drops")
    func tunnelCongestionSamplerAdaptsBitrate() async throws {
        let encoder = RateTrackingEncoder()
        let fastHeartbeat = ControlHeartbeatPolicy(interval: .milliseconds(30), timeout: .seconds(2))
        let fixture = try await makeDualWSSHost(
            heartbeatPolicy: fastHeartbeat,
            encoderFactory: { _ in encoder },
            congestionInterval: .milliseconds(30)
        )
        let controller = fixture.controller
        defer { Task { await controller.stopHosting() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: fixture.clientKey, heartbeatPolicy: fastHeartbeat)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: fixture.port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: fixture.hostKey.publicKey)
        defer { Task { await client.close() } }
        try await waitUntilMain { controller.isSharingBadgeVisible }
        try await completeDualWSSHello(on: client, deviceName: "Congestion Client")
        try await waitUntilMain { controller.isCaptureActive }

        let sessionID = try #require(controller.activeSessionID)
        let initialBitrate = try #require(await controller.captureCoordinator.currentTargetBitrateBps)
        let arbiter = try #require(controller.sessionArbiter)
        try await waitUntilMain(timeout: .seconds(2)) {
            await arbiter.tunnelCongestion(forSession: sessionID)?.controlRTT != nil
        }

        let congestedSample = TunnelCongestionSample(
            controlRTT: .milliseconds(160),
            pendingMediaFrames: 1,
            oldestUnwrittenMediaAge: .milliseconds(60),
            droppedMediaFrames: 2,
            sentMediaFrames: 98,
            videoRecovery: .needsKeyframe
        )
        let congestedSnapshot = try #require(
            HostSessionController.makeCongestionSnapshot(
                sample: congestedSample,
                droppedDelta: 2,
                sentDelta: 98
            )
        )
        let dropDecision = await controller.captureCoordinator.reportCongestion(congestedSnapshot, ownerID: sessionID)
        #expect(dropDecision?.frameAction == .dropDeltaAndWaitForKeyframe)
        let reducedBitrate = try #require(await controller.captureCoordinator.currentTargetBitrateBps)
        #expect(reducedBitrate < initialBitrate)
        #expect(await encoder.updatedRates.isEmpty == false)

        let drainedSample = TunnelCongestionSample(
            controlRTT: .milliseconds(45),
            pendingMediaFrames: 0,
            oldestUnwrittenMediaAge: nil,
            droppedMediaFrames: 2,
            sentMediaFrames: 99,
            videoRecovery: .needsKeyframe
        )
        let drainedSnapshot = try #require(
            HostSessionController.makeCongestionSnapshot(
                sample: drainedSample,
                droppedDelta: 0,
                sentDelta: 1
            )
        )
        let recoveryDecision = await controller.captureCoordinator.reportCongestion(drainedSnapshot, ownerID: sessionID)
        #expect(recoveryDecision?.frameAction == .forceKeyframe)
        #expect(await encoder.keyframeRequestCount >= 1)
    }

    private func completeDualWSSHello(on client: ClientDualWebSocketTransport, deviceName: String) async throws {
        let payload = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion,
            deviceName: deviceName,
            supportsHEVC: true
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: payload))
        let reply = try await client.receiveFrame()
        guard case .welcome = try ControlMessage.decode(reply.payload) else {
            Issue.record("Expected welcome reply")
            return
        }
        let surfaceReply = try await client.receiveFrame()
        guard case .surfaceChanged = try ControlMessage.decode(surfaceReply.payload) else {
            Issue.record("Expected initial surfaceChanged after welcome")
            return
        }
    }

    private func sendHeldKeyAndMouseDown(on client: ClientDualWebSocketTransport) async throws {
        let keyDown = try SurfaceInput(
            surfaceRevision: 1,
            event: .key(scancode: 4, isDown: true, modifiers: [.shift])
        ).encode()
        let mouseDown = try SurfaceInput(
            surfaceRevision: 1,
            event: .pointerButton(
                button: .left,
                isDown: true,
                normalizedX: 0.5,
                normalizedY: 0.5
            )
        ).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: keyDown))
        try await client.sendFrame(WireFrame(channel: .input, payload: mouseDown))
    }

    private func makePeerSession(peerID: String, transport: PeerTransportKind) -> AuthenticatedPeerSession {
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
}

private extension HostFailoverAndCongestionTests {
    func makeDualWSSHost(
        heartbeatPolicy: ControlHeartbeatPolicy,
        encoderFactory: @escaping CaptureSessionCoordinator.EncoderFactory = { _ in
            ScriptedKeyframeEncoder(keyframeFlags: [true, false, false])
        },
        congestionInterval: Duration = .milliseconds(100)
    ) async throws -> DualWSSHostFixture {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "DualWSS Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let injector = StubHIDInjector()
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 1)
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: encoderFactory,
            inputInjector: injector,
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            controlHeartbeatPolicy: heartbeatPolicy,
            tunnelCongestionSampleInterval: congestionInterval
        )
        try await controller.startHosting(port: 0)
        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "studio.example.com",
            tunnelToken: "test-token",
            loopbackPort: 0
        )
        let port = try #require(controller.cloudflareState.loopbackPort)
        return DualWSSHostFixture(
            controller: controller,
            injector: injector,
            hostKey: hostKey,
            clientKey: clientKey,
            port: port
        )
    }
}
