import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite(
    "Dual-WSS Heartbeat, Symmetric Teardown, Probe Reclamation, and Keyframe Mailbox",
    .loopbackNetwork,
    .serialized,
    .timeLimit(.minutes(1))
)
struct DualWebSocketTeardownAndHeartbeatTests {
    @Test("ControlHeartbeat ignores unrelated ordinary pongs and expires on missing heartbeat pong")
    func heartbeatIgnoresOrdinaryPongsAndExpires() {
        let policy = ControlHeartbeatPolicy(interval: .milliseconds(50), timeout: .milliseconds(150))
        let t0 = ContinuousClock.now
        var heartbeat = ControlHeartbeat(policy: policy, now: t0)

        #expect(heartbeat.tick(at: t0 + .milliseconds(49)) == .none)
        guard case let .sendPing(tag) = heartbeat.tick(at: t0 + .milliseconds(50)) else {
            Issue.record("Expected heartbeat ping at interval")
            return
        }
        #expect(ControlHeartbeat.isHeartbeatTag(tag))

        #expect(heartbeat.receive(.pong(timestampMs: 12345), at: t0 + .milliseconds(100)) == .none)
        #expect(heartbeat.receive(.pong(timestampMs: tag ^ 1), at: t0 + .milliseconds(120)) == .none)
        #expect(heartbeat.tick(at: t0 + .milliseconds(200)) == .expired)

        var healthy = ControlHeartbeat(policy: policy, now: t0)
        guard case let .sendPing(tag2) = healthy.tick(at: t0 + .milliseconds(50)) else {
            Issue.record("Expected heartbeat ping")
            return
        }
        let ackAction = healthy.receive(.pong(timestampMs: tag2), at: t0 + .milliseconds(72))
        #expect(ackAction == .measuredRTT(.milliseconds(22)))
        #expect(healthy.latestRTT == .milliseconds(22))
        #expect(healthy.tick(at: t0 + .milliseconds(100)) == .none)
    }

    @Test("Client Dual-WSS control drop discards queued media frames and closes media immediately")
    func clientControlDropDiscardsStaleMediaAndClosesBothLanes() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: nil)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(
            clientStaticKey: clientKey,
            heartbeatPolicy: .disabled
        )
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }

        guard let sessionID = await server.arbiter.waitForActiveSessionID() else {
            Issue.record("Expected active Dual-WSS session")
            return
        }
        let videoPacket = try VideoFramePacket(
            sequence: 1,
            timestampUs: 1000,
            codec: .hevc,
            isKeyframe: true,
            width: 64,
            height: 64,
            payload: Data(repeating: 0xAA, count: 64)
        )
        let videoFrame = try WireFrame(channel: .video, payload: videoPacket.encode())
        try await server.arbiter.sendFrame(videoFrame, forSession: sessionID)
        let frameBuffered = await waitUntil(timeout: .seconds(2)) {
            await client.queuedMediaFrameCount == 1
        }
        #expect(frameBuffered)

        await server.arbiter.terminateSession(sessionID, cause: .connectionClosed)
        let lanesClosed = await waitUntil(timeout: .seconds(2)) {
            await !client.hasOpenLanes
        }
        #expect(lanesClosed)
        #expect(await client.queuedMediaFrameCount == 0)

        do {
            let unexpected = try await client.receiveFrame()
            Issue.record("Expected disconnect error instead of stale queued frame \(unexpected.channel)")
        } catch {
            #expect(error == .connectionClosed)
        }
        let mediaOpen = await client.hasOpenLanes
        #expect(mediaOpen == false)
    }

    @Test("Silent control blackhole triggers heartbeat teardown on both peers within configured timeout")
    func silentControlBlackholeTearsDownWithinHeartbeatTimeout() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let fastPolicy = ControlHeartbeatPolicy(interval: .milliseconds(40), timeout: .milliseconds(120))
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            controlHeartbeatPolicy: fastPolicy
        )
        let disconnected = Mutex(false)
        await arbiter.setSessionEventHandler { event in
            if case .disconnected = event {
                disconnected.withLock { $0 = true }
            }
        }
        let server = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .namedTunnel(accessValidator: nil)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(
            clientStaticKey: clientKey,
            heartbeatPolicy: fastPolicy
        )
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }

        await client.setDropOutboundHeartbeatPongsForTesting(true)
        let timedOut = await waitUntil(timeout: .seconds(2)) {
            let didDisconnect = disconnected.withLock { $0 }
            let active = await arbiter.activeSessionID
            return didDisconnect && active == nil
        }

        #expect(timedOut)
        #expect(disconnected.withLock { $0 } == true)
        let activeSession = await arbiter.activeSessionID
        #expect(activeSession == nil)
    }

    @Test("Abandoned Host probe media bind reclaims automatically within probeBindTTL without traffic")
    func abandonedHostProbeBindReclaimsWithoutTraffic() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: nil),
            probeBindTTL: .milliseconds(100)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let message1 = try initiator.writeMessage()
        let sessionDelegate = DualWebSocketSessionDelegate(isQuickTunnel: false)
        let urlSession = URLSession(
            configuration: loopbackTestSessionConfig(),
            delegate: sessionDelegate,
            delegateQueue: nil
        )
        defer { urlSession.invalidateAndCancel() }
        let controlURL = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/control"))
        let ws = urlSession.webSocketTask(with: controlURL)
        ws.resume()
        let probeWire = try HandshakeClientMessage.probe(noiseMessage1: message1).encode()
        try await ws.send(.data(probeWire))
        guard case let .data(respBytes) = try await ws.receive() else {
            Issue.record("Expected binary response")
            return
        }
        let serverResp = try HandshakeServerResponse.decode(respBytes)
        guard case let .accepted(message2) = serverResp else {
            Issue.record("Expected accepted response")
            return
        }
        _ = try initiator.readMessage(message2)
        var finalized = try initiator.finalizeDualWebSocket(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        let confirm = try finalized.controlSession.encrypt(HandshakeConfirmation.clientTag)
        try await ws.send(.data(confirm))
        _ = try await ws.receive()
        ws.cancel(with: .goingAway, reason: nil)

        let reclaimed = await waitUntil(timeout: .seconds(2)) {
            await server.pendingProbeBindCount == 0
        }
        #expect(reclaimed)
        let remaining = await server.pendingProbeBindCount
        #expect(remaining == 0)
    }

    @Test("DualWebSocketMediaChannel preserves queued keyframe over deltas and latches recovery across gaps")
    func mediaChannelPreservesKeyframeAndLatchesGap() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        var initHS = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        var respHS = try HandshakeState(
            pattern: .ik,
            role: .responder,
            localStatic: hostKey,
            remoteStatic: nil,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let m1 = try initHS.writeMessage()
        _ = try respHS.readMessage(m1)
        let m2 = try respHS.writeMessage()
        _ = try initHS.readMessage(m2)
        let respFin = try respHS.finalizeDualWebSocket(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)

        let channel = DualWebSocketMediaChannel(
            sessionID: UUID(),
            mediaTransport: respFin.mediaSubsession.mediaSession
        )
        let kfPacket = try VideoFramePacket(
            sequence: 1,
            timestampUs: 100,
            codec: .hevc,
            isKeyframe: true,
            width: 64,
            height: 64,
            payload: Data([1, 2, 3, 4])
        )
        let deltaPacket = try VideoFramePacket(
            sequence: 2,
            timestampUs: 200,
            codec: .hevc,
            isKeyframe: false,
            width: 64,
            height: 64,
            payload: Data([5, 6, 7, 8])
        )
        let kfFrame = try WireFrame(channel: .video, payload: kfPacket.encode())
        let deltaFrame = try WireFrame(channel: .video, payload: deltaPacket.encode())
        await channel.enqueueMediaFrame(kfFrame)
        await channel.enqueueMediaFrame(deltaFrame)

        let sample = await channel.congestionSample()
        #expect(sample.pendingMediaFrames == 1)
        #expect(sample.droppedMediaFrames == 1)
        #expect(sample.videoRecovery == .needsKeyframe)
        #expect(await channel.pendingFrameIsKeyframeForTesting == true)
    }

    @Test("Media-lane drop symmetrically closes Host control lane and tears down Client session")
    func mediaLaneDropSymmetricallyClosesControlAndSession() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            controlHeartbeatPolicy: .disabled
        )
        let disconnected = Mutex(false)
        await arbiter.setSessionEventHandler { event in
            if case .disconnected = event {
                disconnected.withLock { $0 = true }
            }
        }
        let server = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .namedTunnel(accessValidator: nil)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(
            clientStaticKey: clientKey,
            heartbeatPolicy: .disabled
        )
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }

        await client.cancelMediaLaneForTesting()
        let tornDown = await waitUntil(timeout: .seconds(2)) {
            let didDisconnect = disconnected.withLock { $0 }
            let active = await arbiter.activeSessionID
            let open = await client.hasOpenLanes
            return didDisconnect && active == nil && !open
        }

        #expect(tornDown)
        #expect(disconnected.withLock { $0 } == true)
        #expect(await arbiter.activeSessionID == nil)
        #expect(await client.hasOpenLanes == false)
    }

    private func waitUntil(
        timeout: Duration,
        interval: Duration = .milliseconds(5),
        condition: () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: interval)
        }
        return await condition()
    }
}

extension DualWebSocketTeardownAndHeartbeatTests {
    @Test("Default heartbeat tick cadence expires within 2.5 seconds even after boundary misses")
    func defaultHeartbeatTickCadenceStaysWithinThreeSecondBudget() {
        let t0 = ContinuousClock.now
        var heartbeat = ControlHeartbeat(policy: .default, now: t0)
        let cadence = heartbeat.tickCadence
        var now = t0 + cadence - .milliseconds(1)
        var expiredAt: Duration?
        for _ in 0 ..< 100 {
            let action = heartbeat.tick(at: now)
            if action == .expired {
                expiredAt = now - t0
                break
            }
            if case .sendPing = action {
                now = now + cadence - .milliseconds(1)
            } else {
                now += cadence
            }
        }
        guard let expiredAt else {
            Issue.record("Expected default ControlHeartbeat to expire")
            return
        }
        #expect(expiredAt < .milliseconds(2500))
    }

    @Test(
        "Peer pings before the interval or with the outstanding tag move no ping or expiry [control:heartbeat-times]"
    )
    func peerPingBeforeIntervalKeepsExactLocalPingAndExpiryTimes() {
        let policy = ControlHeartbeatPolicy.default
        let t0 = ContinuousClock.now
        var heartbeat = ControlHeartbeat(policy: policy, now: t0)
        let peerTag = ControlHeartbeat.correlationBit | 7
        let outstandingTag = ControlHeartbeat.correlationBit | 1
        let pingAt = t0 + policy.interval
        let expiryAt = pingAt + policy.timeout

        let pong = heartbeat.receive(.ping(timestampMs: peerTag), at: pingAt - .milliseconds(1))
        #expect(pong == .sendPong(timestampMs: peerTag))
        #expect(heartbeat.tick(at: pingAt - .milliseconds(1)) == .none)
        #expect(heartbeat.tick(at: pingAt) == .sendPing(timestampMs: outstandingTag))
        let latePong = heartbeat.receive(.ping(timestampMs: outstandingTag), at: expiryAt - .milliseconds(1))
        #expect(latePong == .sendPong(timestampMs: outstandingTag))
        #expect(heartbeat.tick(at: expiryAt - .milliseconds(1)) == .none)
        #expect(heartbeat.tick(at: expiryAt) == .expired)
    }

    @Test("close during control-to-media transition waits for cleanup and blocks media open")
    func closeDuringControlToMediaTransitionWaitsForCleanupAndBlocksMediaOpen() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            controlHeartbeatPolicy: .disabled
        )
        let server = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .namedTunnel(accessValidator: nil)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let hookGate = HandshakeTransitionGate()
        let firstClient = ClientDualWebSocketTransport(
            clientStaticKey: clientKey,
            heartbeatPolicy: .disabled
        )
        await firstClient.setBeforeMediaOpenHookForTesting {
            await hookGate.enterAndWait()
        }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        let firstConnect = Task<Result<DualWebSocketHandshakeResult, NetworkAdapterError>, Never> {
            do throws(NetworkAdapterError) {
                return try await .success(firstClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey))
            } catch {
                return .failure(error)
            }
        }
        await hookGate.waitUntilEntered()

        let closeFinished = Mutex(false)
        let closeTask = Task {
            await firstClient.close()
            closeFinished.withLock { $0 = true }
        }
        try await Task.sleep(for: .milliseconds(40))
        #expect(closeFinished.withLock { $0 } == false)

        await hookGate.release()
        await closeTask.value
        let firstResult = await firstConnect.value
        guard case .failure = firstResult else {
            Issue.record("Expected closed Dual-WSS handshake to fail instead of succeeding")
            return
        }
        #expect(await firstClient.openedMediaSocketCountForTesting == 0)
        #expect(await firstClient.hasOpenLanes == false)

        let replacementClient = ClientDualWebSocketTransport(
            clientStaticKey: clientKey,
            heartbeatPolicy: .disabled
        )
        defer { Task { await replacementClient.close() } }
        _ = try await replacementClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        #expect(await arbiter.waitForActiveSessionID() != nil)
    }
}

private actor HandshakeTransitionGate {
    private var entered = false
    private var released = false
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        entered = true
        for waiter in enteredWaiters {
            waiter.resume()
        }
        enteredWaiters.removeAll()
        guard !released else {
            return
        }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                releaseWaiters.append(continuation)
            }
        }
    }

    func waitUntilEntered() async {
        if entered {
            return
        }
        await withCheckedContinuation { continuation in
            if entered {
                continuation.resume()
            } else {
                enteredWaiters.append(continuation)
            }
        }
    }

    func release() {
        released = true
        for waiter in releaseWaiters {
            waiter.resume()
        }
        releaseWaiters.removeAll()
    }
}
