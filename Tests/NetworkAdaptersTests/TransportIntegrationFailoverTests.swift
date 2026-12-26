import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

private final class FailoverRecordingInjector: HIDEventInjector, @unchecked Sendable {
    private let actions = Mutex<[InjectedHIDAction]>([])

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        actions.withLock { $0.append(action) }
    }

    func recordedActions() -> [InjectedHIDAction] {
        actions.withLock { $0 }
    }
}

private struct AlwaysTrustedPermissionChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
    }
}

private struct FailoverUnlockedSecurityChecker: InputSessionSecurityChecking {
    func isScreenLocked() -> Bool {
        false
    }

    func isSecureEventInputEnabled() -> Bool {
        false
    }
}

@Suite(
    "TransportIntegration Ordered Failover, Probe Safety, and Dual-WSS Control Drop",
    .loopbackNetwork,
    .timeLimit(.minutes(1))
)
struct TransportIntegrationFailoverTests {
    @Test("Ordered probe selects LAN over Tailscale and Cloudflare and cancels losers [control:fo-ordered-probe]")
    func orderedProbeSelectsLANAndFailsOverToTailscaleThenCloudflare() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = try await makeAuthenticatedArbiter(hostKey: hostKey, clientKey: clientKey, policy: .disabled)
        let connectedSessions = Mutex<[UUID]>([])
        await arbiter.setSessionEventHandler { event in
            if case let .connected(session) = event {
                connectedSessions.withLock { $0.append(session.sessionID) }
            }
        }
        let lanServer = HostQuicServer(arbiter: arbiter, configuration: HostQuicConfiguration(hostName: "LAN"))
        let tsServer = HostQuicServer(arbiter: arbiter, configuration: HostQuicConfiguration(hostName: "TS"))
        let probeBindClock = ManualTestClock()
        let cfServer = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .namedTunnel(accessValidator: nil),
            probeBindTTL: .milliseconds(120),
            probeBindClock: probeBindClock
        )
        let lanPort = try await lanServer.listen(port: 0)
        let tsPort = try await tsServer.listen(port: 0)
        let cfPort = try await cfServer.listen(port: 0)
        defer {
            Task {
                await lanServer.stop()
                await tsServer.stop()
                await cfServer.stop()
            }
        }

        let routes: [TransportRoute] = try [
            .localNetwork(host: "127.0.0.1", port: lanPort),
            .tailnet(TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")),
            .cloudflareNamedTunnel(hostname: "studio.example.com")
        ]
        let ports = LoopbackRoutePorts(tailnet: tsPort, dualWSS: cfPort)
        #expect(try await probeWinner(routes, ports: ports, clientKey: clientKey, hostKey: hostKey) == routes[0])
        #expect(connectedSessions.withLock { $0 }.isEmpty)
        #expect(await arbiter.activeSessionID == nil)

        await lanServer.stop()
        #expect(try await probeWinner(routes, ports: ports, clientKey: clientKey, hostKey: hostKey) == routes[1])

        await tsServer.stop()
        #expect(try await probeWinner(routes, ports: ports, clientKey: clientKey, hostKey: hostKey) == routes[2])

        try await abandonProbeAfterHostRegistersBind(port: cfPort, clientKey: clientKey, hostKey: hostKey)
        #expect(await cfServer.pendingProbeBindCount >= 1)
        await waitUntil { probeBindClock.pendingSleepCount >= 1 }
        await probeBindClock.advance(by: cfServer.probeBindTTL)
        await waitUntil { await cfServer.pendingProbeBindCount == 0 }

        let cfClient = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .disabled)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: cfPort)
        _ = try await cfClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await cfClient.close() } }
        await waitUntil { await arbiter.activeSessionID != nil && connectedSessions.withLock { $0 }.count == 1 }
        #expect(await arbiter.activeSessionID != nil)
        #expect(connectedSessions.withLock { $0 }.count == 1)
    }

    @Test("Dual-WSS abrupt and silent control drops close media and release Host inputs [control:fo-wss-drop]")
    func dualWSSAbruptAndSilentDropsCloseLanesAndReleaseHeldInputs() async throws {
        try await assertDualWSSDropReleasesInputs(silentBlackhole: false)
        try await assertDualWSSDropReleasesInputs(silentBlackhole: true)
    }
}

private extension TransportIntegrationFailoverTests {
    func makeAuthenticatedArbiter(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        policy: ControlHeartbeatPolicy
    ) async throws -> HostSessionArbiter {
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        return HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            defaultInputEnabled: true,
            controlHeartbeatPolicy: policy
        )
    }

    struct LoopbackRoutePorts {
        let tailnet: UInt16
        let dualWSS: UInt16
    }

    func probeWinner(
        _ routes: [TransportRoute],
        ports: LoopbackRoutePorts,
        clientKey: NoisePrivateKey,
        hostKey: NoisePrivateKey
    ) async throws -> TransportRoute? {
        let hostPublicKey = hostKey.publicKey
        var planner = try FailoverPlanner(routes: routes)
        let cycle = try planner.nextCycle()
        let schedule = ScheduledRouteProbe.schedule(
            for: cycle,
            staggerOverride: .milliseconds(15),
            perRouteTimeout: .seconds(1)
        )
        let outcome = await OrderedRouteProbe.preferred(schedule) { _, scheduled throws(NetworkAdapterError) -> Int in
            let quicPort: UInt16
            switch scheduled.route {
            case let .localNetwork(_, port):
                quicPort = port
            case .tailnet:
                quicPort = ports.tailnet
            case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
                let endpoint = try DualWebSocketEndpoint(loopbackPort: ports.dualWSS)
                let probe = ClientDualWebSocketTransport(clientStaticKey: clientKey)
                return try await probe.probe(
                    endpoint: endpoint,
                    hostPublicKey: hostPublicKey,
                    timeoutSeconds: 1.0
                ).latencyMs
            }
            let probe = ClientQuicTransport(clientStaticKey: clientKey)
            return try await probe.probe(
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: 1.0
            ).latencyMs
        }
        if case let .selected(index, _, _) = outcome {
            return schedule[index].route
        }
        return nil
    }

    func assertDualWSSDropReleasesInputs(silentBlackhole: Bool) async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let policy: ControlHeartbeatPolicy = silentBlackhole
            ? ControlHeartbeatPolicy(interval: .milliseconds(40), timeout: .milliseconds(120))
            : .disabled
        let arbiter = try await makeAuthenticatedArbiter(hostKey: hostKey, clientKey: clientKey, policy: policy)
        let injector = FailoverRecordingInjector()
        let inputEngine = InputEngine(
            injector: injector,
            permissionChecker: AlwaysTrustedPermissionChecker(),
            sessionSecurityChecker: FailoverUnlockedSecurityChecker()
        )
        await wireInputEngineHandlers(arbiter: arbiter, inputEngine: inputEngine)

        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: policy)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }

        try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        try await sendHeldInputs(on: client, inputEngine: inputEngine)
        if silentBlackhole {
            await client.setDropOutboundHeartbeatPongsForTesting(true)
        } else {
            await client.close()
        }

        try await waitForCondition(timeout: .seconds(3)) {
            let active = await arbiter.activeSessionID
            let held = await inputEngine.hasHeldInputs
            let openLanes = await client.hasOpenLanes
            return active == nil && !held && !openLanes
        }

        #expect(await inputEngine.heldKeyCount == 0)
        #expect(await inputEngine.heldMouseButtonCount == 0)
        #expect(await inputEngine.activeModifiers.isEmpty)
        #expect(injector.recordedActions().contains { action in
            if case .key(scancode: 4, isDown: false, _) = action {
                return true
            }
            return false
        })
    }

    func sendHeldInputs(on client: ClientDualWebSocketTransport, inputEngine: InputEngine) async throws {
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
        try await waitForCondition {
            let keys = await inputEngine.heldKeyCount
            let buttons = await inputEngine.heldMouseButtonCount
            return keys == 1 && buttons == 1
        }
    }

    func wireInputEngineHandlers(arbiter: HostSessionArbiter, inputEngine: InputEngine) async {
        await arbiter.setSessionEventHandler { event in
            switch event {
            case let .connected(session):
                await inputEngine.activateSession(session.sessionID, inputEnabled: true)
            case .pairingStarted, .pairingFailed, .phoneWentSilent:
                break
            case let .disconnected(sessionID, _, _):
                await inputEngine.endSession(sessionID, reason: .disconnect)
            }
        }
        await arbiter.setFrameHandler { sessionID, action, host in
            if case let .acceptInput(surfaceInput) = action,
               let phase = await host.sessionPhase(for: sessionID) {
                try? await inputEngine.handleInput(surfaceInput.event, sessionID: sessionID, sessionPhase: phase)
            }
        }
    }

    func abandonProbeAfterHostRegistersBind(
        port: UInt16,
        clientKey: NoisePrivateKey,
        hostKey: NoisePrivateKey
    ) async throws {
        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostDualWebSocketServer.protocolPrologue
        )
        let urlSession = URLSession(
            configuration: loopbackTestSessionConfig(),
            delegate: DualWebSocketSessionDelegate(isQuickTunnel: false),
            delegateQueue: nil
        )
        defer { urlSession.invalidateAndCancel() }
        let control = try urlSession.webSocketTask(with: #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/control")))
        control.resume()
        try await control.send(.data(HandshakeClientMessage.probe(noiseMessage1: initiator.writeMessage()).encode()))
        guard case let .data(response) = try await control.receive(),
              case let .accepted(message2) = try HandshakeServerResponse.decode(response)
        else {
            Issue.record("Expected the Host to accept the probe handshake")
            return
        }
        _ = try initiator.readMessage(message2)
        var lanes = try initiator.finalizeDualWebSocket(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        try await control.send(.data(lanes.controlSession.encrypt(HandshakeConfirmation.clientTag)))
        _ = try await control.receive()
        control.cancel(with: .goingAway, reason: nil)
    }

    func waitUntil(_ condition: () async -> Bool) async {
        while await !condition(), !Task.isCancelled {
            await Task.yield()
        }
    }

    func waitForCondition(
        timeout: Duration = .seconds(2),
        condition: () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for integration condition")
    }
}
