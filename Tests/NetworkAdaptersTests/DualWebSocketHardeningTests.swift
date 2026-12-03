import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Dual-WSS Connection Tracking, Handshake Deadlines, and Inbound Queueing", .serialized, .timeLimit(.minutes(1)))
struct DualWebSocketHardeningTests {
    @Test("Tunnel shutdown closes stalled pre-upgrade TCP and stalled /v1/ws/media sockets")
    func shutdownClosesStalledPreUpgradeAndMediaSockets() async throws {
        let server = HostDualWebSocketServer(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore()
        )
        let port = try await server.listen(port: 0)

        let rawClient = try NWConnection(
            host: .ipv4(.loopback),
            port: #require(NWEndpoint.Port(rawValue: port)),
            using: .tcp
        )
        let clientQueue = DispatchQueue(label: "uk.co.comonad.vetro.test.s9")
        try await waitUntilConnectionReady(rawClient, queue: clientQueue)
        defer { rawClient.cancel() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let mediaURL = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/media"))
        let mediaWS = session.webSocketTask(with: mediaURL)
        mediaWS.resume()

        try await Task.sleep(for: .milliseconds(100))
        await server.stop()

        let rawClosed = await didReceiveEOFOrError(on: rawClient, timeoutSeconds: 0.5)
        let mediaClosed = await didWebSocketClose(mediaWS, timeoutSeconds: 0.5)
        #expect(rawClosed)
        #expect(mediaClosed)
        #expect(await server.inFlightStreams.isEmpty)
    }

    @Test("Handshake deadline closes stalled pre-upgrade TCP and stalled /v1/ws/media sockets automatically")
    func handshakeDeadlineClosesStalledPreUpgradeAndMediaSockets() async throws {
        let server = HostDualWebSocketServer(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore(),
            handshakeTimeoutSeconds: 0.2
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let rawClient = try NWConnection(
            host: .ipv4(.loopback),
            port: #require(NWEndpoint.Port(rawValue: port)),
            using: .tcp
        )
        let clientQueue = DispatchQueue(label: "uk.co.comonad.vetro.test.s9.deadline")
        try await waitUntilConnectionReady(rawClient, queue: clientQueue)
        defer { rawClient.cancel() }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let mediaURL = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/media"))
        let mediaWS = session.webSocketTask(with: mediaURL)
        mediaWS.resume()

        let rawClosed = await didReceiveEOFOrError(on: rawClient, timeoutSeconds: 1.0)
        let mediaClosed = await didWebSocketClose(mediaWS, timeoutSeconds: 1.0)
        #expect(rawClosed)
        #expect(mediaClosed)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await server.inFlightStreams.isEmpty)
    }

    @Test("Client inbound media backlog stays bounded and never delays control frames")
    func clientInboundMediaBacklogBoundedAndControlPrioritized() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(
                id: "c1",
                name: "iPhone",
                publicKey: clientKey.publicKey,
                pairedAtUnixSeconds: 1_800_000_000
            )
        )
        let server = HostDualWebSocketServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        let arbiter = await server.arbiter
        let sessionID = try #require(await arbiter.waitForActiveSessionID())

        for seq in UInt64(1) ... 12 {
            let media = try VideoFramePacket(
                sequence: seq,
                timestampUs: seq * 16666,
                codec: .h264,
                isKeyframe: true,
                width: 640,
                height: 360,
                payload: Data(repeating: UInt8(seq), count: 4096)
            )
            try await arbiter.sendFrame(WireFrame(channel: .video, payload: media.encode()), forSession: sessionID)
            try await waitForNetworkTestCondition(label: "client inbound media \(seq)") {
                await UInt64(client.queuedMediaFrameCount) + client.droppedInboundMediaFrameCount >= seq
            }
        }
        let pongPayload = try ControlMessage.pong(timestampMs: 999).encode()
        try await arbiter.sendFrame(WireFrame(channel: .control, payload: pongPayload), forSession: sessionID)
        try await waitForNetworkTestCondition(label: "control pong") { await client.queuedControlFrameCount >= 1 }

        let first = try await client.receiveFrame()
        #expect(first.channel == .control)
        #expect(try ControlMessage.decode(first.payload) == .pong(timestampMs: 999))

        let queuedMediaCount = await client.queuedMediaFrameCount
        #expect((1 ... 2).contains(queuedMediaCount))
        var receivedVideoSeqs: [UInt64] = []
        for _ in 0 ..< queuedMediaCount {
            let frame = try await runWithTimeout(seconds: 1.0) { try await client.receiveFrame() }
            #expect(frame.channel == .video)
            try receivedVideoSeqs.append(VideoFramePacket.decode(frame.payload).sequence)
        }
        #expect(await client.queuedMediaFrameCount == 0 && receivedVideoSeqs.last == 12)
        #expect(await client.droppedInboundMediaFrameCount > 0)
        if receivedVideoSeqs.count == 2 {
            #expect(receivedVideoSeqs[0] < receivedVideoSeqs[1])
        }
    }

    @Test("Active QUIC session keeps serving frames during Dual-WSS media ACK and survives ACK failure")
    func activeQUICSessionSurvivesTrafficDuringFailedMediaAck() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(
                id: "c1",
                name: "iPhone",
                publicKey: clientKey.publicKey,
                pairedAtUnixSeconds: 1_800_000_000
            )
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        await arbiter.setFrameHandler { sessionID, action, host in
            if case let .acceptControl(.ping(ts)) = action,
               let payload = try? ControlMessage.pong(timestampMs: ts).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        }
        let quic = HostQuicServer(arbiter: arbiter)
        let dualWSS = HostDualWebSocketServer(arbiter: arbiter)
        let gate = HardeningPauseGate()
        await dualWSS.setMediaReadySendHook { () async throws(NetworkAdapterError) in
            await gate.pauseOnce()
            throw .connectionClosed
        }
        let quicPort = try await quic.listen(port: 0)
        let wssPort = try await dualWSS.listen(port: 0)
        defer {
            Task {
                await gate.release()
                await quic.stop()
                await dualWSS.stop()
            }
        }

        let quicClient = ClientQuicTransport(clientStaticKey: clientKey)
        let wssClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer {
            Task {
                await quicClient.close()
                await wssClient.close()
            }
        }
        _ = try await quicClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        let quicSessionID = try #require(await arbiter.activeSessionID)

        let endpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)
        let wssTask = Task { try await wssClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey) }
        await gate.waitUntilPaused()

        try await expectQUICPong(on: quicClient, timestampMs: 111)
        await gate.release()
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await wssTask.value
        }

        #expect(await arbiter.activeSessionID == quicSessionID)
        try await expectQUICPong(on: quicClient, timestampMs: 222)
    }

    @Test("Media ACK write stays tracked on stop and enforces handshake deadline")
    func mediaAckWriteStaysTrackedOnStopAndEnforcesDeadline() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
        )
        let deadlineServer = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            handshakeTimeoutSeconds: 0.2
        )
        await deadlineServer.setMediaReadySendHook { () async throws(NetworkAdapterError) in
            try? await Task.sleep(for: .seconds(2))
        }
        let deadlinePort = try await deadlineServer.listen(port: 0)
        defer { Task { await deadlineServer.stop() } }
        let deadlineClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await deadlineClient.close() } }
        let deadlineEndpoint = try DualWebSocketEndpoint(loopbackPort: deadlinePort)

        let startedAt = ContinuousClock.now
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await deadlineClient.connect(endpoint: deadlineEndpoint, hostPublicKey: hostKey.publicKey)
        }
        #expect(startedAt.duration(to: .now) < .seconds(1))
        #expect(await deadlineServer.boundMediaAttachments.isEmpty)

        let stopServer = HostDualWebSocketServer(hostStaticKey: hostKey, peerStore: peerStore)
        let gate = HardeningPauseGate()
        await stopServer.setMediaReadySendHook { () async throws(NetworkAdapterError) in
            await gate.pauseOnce()
        }
        let stopPort = try await stopServer.listen(port: 0)
        defer {
            Task {
                await gate.release()
                await stopServer.stop()
            }
        }
        let stopClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await stopClient.close() } }
        let stopEndpoint = try DualWebSocketEndpoint(loopbackPort: stopPort)
        let connectTask = Task { try await stopClient.connect(endpoint: stopEndpoint, hostPublicKey: hostKey.publicKey)
        }
        await gate.waitUntilPaused()
        #expect(await stopServer.boundMediaAttachments.count == 1)
        await stopServer.stop()
        await gate.release()
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await runWithTimeout(seconds: 0.5) { try await connectTask.value }
        }
        #expect(await stopServer.boundMediaAttachments.isEmpty)
    }
}

extension DualWebSocketHardeningTests {
    @Test("Cancelled candidate after media ACK never displaces active QUIC session")
    func cancelledCandidateAfterMediaAckNeverDisplacesActiveQUICSession() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        await arbiter.setFrameHandler { sessionID, action, hostArbiter in
            if case let .acceptControl(.ping(ts)) = action,
               let payload = try? ControlMessage.pong(timestampMs: ts).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await hostArbiter.sendFrame(frame, forSession: sessionID)
            }
        }
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }
        let quicClient = ClientQuicTransport(clientStaticKey: clientKey)
        defer { Task { await quicClient.close() } }
        _ = try await quicClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        let originalSessionID = try #require(await arbiter.activeSessionID)
        try await expectQUICPong(on: quicClient, timestampMs: 111)

        let wsListenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: wsListenerID)
        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let msg1 = try initiator.writeMessage(payload: Data())
        let channel = StubArbiterWireChannel(initiator: initiator)
        let gate = HardeningPauseGate()
        let rolledBack = Mutex(false)
        let candidateTask = launchDeferredReconnectCandidate(
            arbiter: arbiter,
            listenerID: wsListenerID,
            handshake: (msg1, channel),
            gate: gate,
            onRollback: { rolledBack.withLock { $0 = true } }
        )
        try await runWithTimeout(seconds: 2) {
            await gate.waitUntilPaused()
        }
        candidateTask.cancel()
        await gate.release()

        do {
            _ = try await candidateTask.value
            Issue.record("Expected cancelled candidate to throw connectionClosed")
        } catch let error as NetworkAdapterError {
            #expect(error == .connectionClosed)
        }
        #expect(rolledBack.withLock { $0 })
        #expect(await arbiter.activeSessionID == originalSessionID)
        try await expectQUICPong(on: quicClient, timestampMs: 222)
    }

    @Test("Failed stream send cancels the underlying NWConnection instead of stranding it open")
    func failedStreamSendCancelsUnderlyingNWConnection() async throws {
        let queue = DispatchQueue(label: "test.loopback.send.cancel")
        let cancelled = Mutex(false)
        let listener = try NWListener(using: .tcp, on: .any)
        let accepted = Mutex<NWConnection?>(nil)
        listener.newConnectionHandler = { conn in
            accepted.withLock { $0 = conn }
            conn.start(queue: queue)
            conn.forceCancel()
        }
        listener.start(queue: queue)
        defer { listener.cancel() }
        var port: NWEndpoint.Port?
        for _ in 0 ..< 50 where port == nil {
            if let bound = listener.port, bound != .any {
                port = bound
            } else {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        let connection = try NWConnection(host: .ipv4(.loopback), port: #require(port), using: .tcp)
        connection.stateUpdateHandler = {
            if case .cancelled = $0 {
                cancelled.withLock { $0 = true }
            }
        }
        connection.start(queue: queue)
        let stream = LoopbackWebSocketStream(connection: connection, queue: queue)
        await #expect(throws: NetworkAdapterError.connectionClosed) {
            for _ in 0 ..< 10 {
                try await stream.sendRawBytes(Data(repeating: 0x41, count: 16384))
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        await stream.close()
        try await Task.sleep(for: .milliseconds(50))
        #expect(cancelled.withLock { $0 })
    }
}

private func launchDeferredReconnectCandidate(
    arbiter: HostSessionArbiter,
    listenerID: UUID,
    handshake: (msg1: Data, channel: StubArbiterWireChannel),
    gate: HardeningPauseGate,
    onRollback: @escaping @Sendable () -> Void
) -> Task<AuthenticatedPeerSession?, any Error> {
    Task {
        let routeContext = PeerRouteContext(
            listenerID: listenerID,
            acceptedEpoch: 1,
            transportKind: .cloudflareNamedTunnel,
            remoteAddress: nil,
            tailscalePeerIdentity: nil,
            tailscaleLocalAPIGeneration: nil,
            requiresQuickTunnelApproval: false
        )
        let hooks = MediaRegistrationHooks(
            sessionRegistrar: { _, _ in
                MediaSubsessionRegistration(
                    mediaSender: StubArbiterMediaSender(),
                    awaitBind: {},
                    finishAttach: { await gate.pauseOnce() },
                    activateMedia: {},
                    rollback: { onRollback() }
                )
            },
            probeRegistrar: nil
        )
        return try await arbiter.authenticateClientMessage(
            .reconnect(noiseMessage1: handshake.msg1),
            routeContext: routeContext,
            on: handshake.channel,
            mediaHooks: hooks
        )
    }
}

private final class StubArbiterMediaSender: HostSessionMediaSender {
    func enqueueMediaFrame(_: WireFrame) async {}
    func closeMedia() async {}
}

private actor StubArbiterWireChannel: HostSessionWireChannel {
    private var initiator: HandshakeState
    private var confirmationBytes = Data()

    init(initiator: HandshakeState) {
        self.initiator = initiator
    }

    func sendHandshakeBytes(_ data: Data) async throws(NetworkAdapterError) {
        guard confirmationBytes.isEmpty,
              case let .accepted(message2) = try? HandshakeServerResponse.decode(data)
        else {
            return
        }
        do {
            _ = try initiator.readMessage(message2)
            var transport = try initiator.finalize()
            confirmationBytes = try transport.encrypt(HandshakeConfirmation.clientTag)
        } catch {
            throw .connectionClosed
        }
    }

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        confirmationBytes
    }

    func sendEncryptedFrame(_: Data) async throws(NetworkAdapterError) {}
    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        throw .connectionClosed
    }

    func setDisconnectHandler(_: (@Sendable () -> Void)?) async {}
    func close() async {}
}

private func expectQUICPong(on client: ClientQuicTransport, timestampMs: UInt64) async throws {
    let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: timestampMs).encode())
    try await client.sendFrame(ping)
    let pong = try await runWithTimeout(seconds: 0.5) { try await client.receiveFrame() }
    #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: timestampMs))
}

private actor HardeningPauseGate {
    private var paused = false
    private var released = false
    private var pausedWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pauseOnce() async {
        guard !paused, !released else { return }
        paused = true
        pausedWaiter?.resume()
        pausedWaiter = nil
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                releaseWaiter = continuation
            }
        }
    }

    func waitUntilPaused() async {
        if paused {
            return
        }
        await withCheckedContinuation { pausedWaiter = $0 }
    }

    func release() {
        released = true
        pausedWaiter?.resume()
        pausedWaiter = nil
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

private func didReceiveEOFOrError(on connection: NWConnection, timeoutSeconds: TimeInterval) async -> Bool {
    await (try? runWithTimeout(seconds: timeoutSeconds) {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, isComplete, error in
                continuation.resume(returning: error != nil || isComplete || (data?.isEmpty ?? true))
            }
        }
    }) ?? false
}

private func didWebSocketClose(_ task: URLSessionWebSocketTask, timeoutSeconds: TimeInterval) async -> Bool {
    await (try? runWithTimeout(seconds: timeoutSeconds) {
        await (try? task.receive()) == nil
    }) ?? false
}
