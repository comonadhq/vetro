import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

private final class AtomicIntCounter: Sendable {
    private let value = Mutex(0)

    var current: Int {
        value.withLock { $0 }
    }

    func increment() {
        value.withLock { $0 += 1 }
    }
}

private actor LaneWritePauseGate {
    private var pauseEveryWrite: Bool
    private var armed = true
    private var paused = false
    private var pausedWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    init(pauseEveryWrite: Bool = false) {
        self.pauseEveryWrite = pauseEveryWrite
    }

    func pauseWriteIfArmed() async {
        guard armed else { return }
        if !pauseEveryWrite { armed = false }
        paused = true
        resumeAll(&pausedWaiters)
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if paused, !Task.isCancelled {
                    releaseWaiters.append(continuation)
                } else {
                    continuation.resume()
                }
            }
        } onCancel: {
            Task { await self.releaseAll() }
        }
    }

    func waitUntilPaused() async -> Bool {
        if paused { return true }
        await withCheckedContinuation { continuation in
            if paused { continuation.resume() } else { pausedWaiters.append(continuation) }
        }
        return true
    }

    func releaseOne() {
        paused = false
        resumeAll(&releaseWaiters)
    }

    func releaseAll() {
        armed = false
        pauseEveryWrite = false
        releaseOne()
    }

    private func resumeAll(_ waiters: inout [CheckedContinuation<Void, Never>]) {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private final class SentChannelRecorder: Sendable {
    private let channels = Mutex<[ChannelKind]>([])

    func append(_ channel: ChannelKind) {
        channels.withLock { $0.append(channel) }
    }

    func snapshot() -> [ChannelKind] {
        channels.withLock { $0 }
    }
}

private struct PairedMediaKeys {
    let host = NoisePrivateKey()
    let client = NoisePrivateKey()
    var peerStore: InMemoryPeerStore {
        InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: client.publicKey, pairedAtUnixSeconds: 100)
        ])
    }
}

private struct DualWSSHarness {
    let server: HostDualWebSocketServer
    let client: ClientDualWebSocketTransport
    let arbiter: HostSessionArbiter
    let mediaGate: LaneWritePauseGate
    let hostSentChannels: SentChannelRecorder
    let bulkCounter: AtomicIntCounter
}

private struct QuicHarness {
    let server: HostQuicServer
    let client: ClientQuicTransport
    let arbiter: HostSessionArbiter
    let bulkCounter: AtomicIntCounter
}

@Suite("Weighted Media Lanes Integration (Dual-WSS & QUIC)", .loopbackNetwork, .timeLimit(.minutes(1)))
struct MediaLaneIntegrationTests {
    @Test("Dual-WSS preserves keyframes, 1:2:1 lanes, and control [control:prod-dualwss-control-no-stall]")
    func dualWSSWeightedLanesAndUnblockedControl() async throws {
        try await runDualWSSWeightedMediaScenario(preQueueTailFrames: false)
        try await runDualWSSWeightedMediaScenario(preQueueTailFrames: true)
    }

    private func runDualWSSWeightedMediaScenario(preQueueTailFrames: Bool) async throws {
        let harness = try await makeDualWSSPair()
        defer {
            Task {
                await harness.mediaGate.releaseAll()
                await harness.client.close()
                await harness.server.stop()
            }
        }
        let sessionID = try #require(await harness.arbiter.waitForActiveSessionID())

        try await harness.arbiter.sendFrame(makeVideoFrame(sequence: 1, isKeyframe: true), forSession: sessionID)
        #expect(await harness.mediaGate.waitUntilPaused())

        try await harness.arbiter.sendFrame(makeVideoFrame(sequence: 2, isKeyframe: true), forSession: sessionID)
        for seq in UInt64(1) ... 4 {
            try await harness.arbiter.sendFrame(makeAudioFrame(sequence: seq), forSession: sessionID)
        }
        try await sendBulkChunks(count: 3, send: harness.client.sendFrame)
        try await verifyControlPingRoundTrips(
            range: 10 ... 14,
            send: harness.client.sendFrame,
            receive: harness.client.receiveFrame
        )
        #expect(await waitUntilMediaCondition { harness.bulkCounter.current == 3 })

        let firstMedia = try await receiveNextWithRegisteredReader(on: harness)
        #expect(firstMedia.channel == .video)
        #expect(try VideoFramePacket.decode(firstMedia.payload).sequence == 1)

        try await verifyDualWSSTailFrames(on: harness, preQueueTailFrames: preQueueTailFrames)
        #expect(harness.hostSentChannels.snapshot() == [.video, .audio, .audio, .video, .audio, .audio])

        for seq in UInt64(100) ... 103 {
            try await harness.arbiter.sendFrame(makeAudioFrame(sequence: seq), forSession: sessionID)
        }
        #expect(await waitUntilMediaCondition { await harness.client.queuedMediaFrameCount == 4 })
        await harness.client.flushInboundAudio()
        #expect(await harness.client.queuedMediaFrameCount == 0)
    }

    private func receiveNextWithRegisteredReader(on harness: DualWSSHarness) async throws -> WireFrame {
        #expect(await harness.mediaGate.waitUntilPaused())
        let readTask = Task { try await harness.client.receiveFrame() }
        #expect(await waitUntilMediaCondition { await harness.client.inboundWaiterCount == 1 })
        await harness.mediaGate.releaseOne()
        return try await readTask.value
    }

    private func verifyDualWSSTailFrames(on harness: DualWSSHarness, preQueueTailFrames: Bool) async throws {
        var tailChannels: [ChannelKind] = []
        var tailVideoSeqs: [UInt64] = []
        var tailAudioSeqs: [UInt64] = []
        if preQueueTailFrames {
            #expect(await harness.client.inboundWaiterCount == 0)
            await harness.mediaGate.releaseAll()
            #expect(await waitUntilMediaCondition { await harness.client.queuedMediaFrameCount == 5 })
        }
        for _ in 0 ..< 5 {
            let frame = preQueueTailFrames
                ? try await harness.client.receiveFrame()
                : try await receiveNextWithRegisteredReader(on: harness)
            tailChannels.append(frame.channel)
            if frame.channel == .video {
                try tailVideoSeqs.append(VideoFramePacket.decode(frame.payload).sequence)
            } else if frame.channel == .audio {
                try tailAudioSeqs.append(AudioFramePacket.decode(frame.payload).sequence)
            }
        }
        if !preQueueTailFrames {
            #expect(await harness.client.queuedMediaFrameCount == 0)
            await harness.mediaGate.releaseAll()
        }
        let expectedChannels: [ChannelKind] = preQueueTailFrames
            ? [.audio, .video, .audio, .audio, .audio]
            : [.audio, .audio, .video, .audio, .audio]
        #expect(tailChannels == expectedChannels)
        #expect(tailVideoSeqs == [2])
        #expect(tailAudioSeqs == [1, 2, 3, 4])
    }

    @Test("QUIC applies weighted lanes, control priority, and flushAudio [control:prod-bulk-weighted-lanes]")
    func quicWeightedLanesControlPriorityAndFlushAudio() async throws {
        let harness = try await makeQuicPair()
        defer {
            Task {
                await harness.client.close()
                await harness.server.stop()
            }
        }
        let sessionID = try #require(await harness.arbiter.waitForActiveSessionID())

        let writeGate = LaneWritePauseGate()
        await harness.arbiter.setControlWriteInterceptorForTesting { _, proceed throws(NetworkAdapterError) in
            await writeGate.pauseWriteIfArmed()
            try await proceed()
        }

        try await harness.arbiter.sendFrame(makeVideoFrame(sequence: 1, isKeyframe: true), forSession: sessionID)
        #expect(await writeGate.waitUntilPaused())

        try await harness.arbiter.sendFrame(makeVideoFrame(sequence: 2, isKeyframe: true), forSession: sessionID)
        try await harness.arbiter.sendFrame(makeAudioFrame(sequence: 1), forSession: sessionID)
        try await harness.arbiter.sendFrame(makeAudioFrame(sequence: 2), forSession: sessionID)
        let pongFrame = try WireFrame(channel: .control, payload: ControlMessage.pong(timestampMs: 77).encode())
        let controlSend = Task { try await harness.arbiter.sendFrame(pongFrame, forSession: sessionID) }
        try await Task.sleep(for: .milliseconds(25))

        await harness.arbiter.flushAudio(forSession: sessionID)
        let firstTask = Task { try await harness.client.receiveFrame() }
        try await Task.sleep(for: .milliseconds(20))
        await writeGate.releaseAll()
        try await controlSend.value

        let first = try await firstTask.value
        let second = try await harness.client.receiveFrame()
        let third = try await harness.client.receiveFrame()
        #expect(first.channel == .video)
        #expect(try VideoFramePacket.decode(first.payload).sequence == 1)
        #expect(second.channel == .control)
        #expect(try ControlMessage.decode(second.payload) == .pong(timestampMs: 77))
        #expect(third.channel == .video)
        #expect(try VideoFramePacket.decode(third.payload).sequence == 2)

        try await sendBulkChunks(count: 4, send: harness.client.sendFrame)
        try await verifyControlPingRoundTrips(
            range: 88 ... 88,
            send: harness.client.sendFrame,
            receive: harness.client.receiveFrame
        )
        #expect(await waitUntilMediaCondition { harness.bulkCounter.current == 4 })

        for seq in UInt64(200) ... 202 {
            try await harness.arbiter.sendFrame(makeAudioFrame(sequence: seq), forSession: sessionID)
        }
        #expect(await waitUntilMediaCondition { await harness.client.queuedInboundMediaCount == 3 })
        await harness.client.flushInboundAudio()
        #expect(await harness.client.queuedInboundMediaCount == 0)
    }

    @Test("S4: Stalled QUIC bulk write expires on writeTimeout and terminates session instead of blocking control")
    func stalledQuicBulkWriteTimesOutAndFailsControlSend() async throws {
        let keys = PairedMediaKeys()
        let arbiter = HostSessionArbiter(hostStaticKey: keys.host, peerStore: keys.peerStore)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: keys.client, writeTimeoutSeconds: 0.15)
        let gate = LaneWritePauseGate()
        defer { Task { await releaseQuicTestResources(gate: gate, client: client, server: server) } }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: keys.host.publicKey)
        await client.setWriteInterceptorForTesting { _, proceed throws(NetworkAdapterError) in
            await gate.pauseWriteIfArmed()
            try await proceed()
        }

        let chunk = try BulkFrame.chunk(
            FileChunk(transferID: FileTransferID(UUID()), offset: 0, bytes: Data(repeating: 0x11, count: 1024))
        )
        try await client.sendFrame(WireFrame(channel: .bulk, payload: chunk.encode()))
        #expect(await gate.waitUntilPaused())

        let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 99).encode())
        let controlError = await awaitWriteTimeout(
            message: "control send stalled past QUIC write deadline",
            gate: gate,
            client: client,
            server: server,
            operation: { try await client.sendFrame(ping) }
        )
        #expect(controlError == .requestTimedOut)
        await gate.releaseAll()
    }

    @Test(
        "S13: Stalled Host QUIC media write expires on writeTimeout and terminates session instead of blocking control"
    )
    func stalledHostQuicMediaWriteTimesOutAndFailsControlSend() async throws {
        let keys = PairedMediaKeys()
        let arbiter = HostSessionArbiter(hostStaticKey: keys.host, peerStore: keys.peerStore, writeTimeoutSeconds: 0.15)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: keys.client)
        let gate = LaneWritePauseGate()
        defer { Task { await releaseQuicTestResources(gate: gate, client: client, server: server) } }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: keys.host.publicKey)
        let sessionID = try #require(await arbiter.waitForActiveSessionID())
        await arbiter.setControlWriteInterceptorForTesting { _, proceed throws(NetworkAdapterError) in
            await gate.pauseWriteIfArmed()
            try await proceed()
        }

        try await arbiter.sendFrame(makeVideoFrame(sequence: 1, isKeyframe: true), forSession: sessionID)
        #expect(await gate.waitUntilPaused())

        let policyFrame = try WireFrame(channel: .control, payload: ControlMessage.setInputEnabled(false).encode())
        let controlError = await awaitWriteTimeout(
            message: "Host control send stalled past QUIC write deadline",
            gate: gate,
            client: client,
            server: server,
            operation: { try await arbiter.sendFrame(policyFrame, forSession: sessionID) }
        )
        #expect(controlError == .requestTimedOut)
        #expect(await waitUntilMediaCondition(timeout: .seconds(1)) { await arbiter.activeSessionID == nil })
        await gate.releaseAll()
    }

    private func releaseQuicTestResources(
        gate: LaneWritePauseGate,
        client: ClientQuicTransport,
        server: HostQuicServer
    ) async {
        await gate.releaseAll()
        await client.close()
        await server.stop()
    }

    private func awaitWriteTimeout(
        message: String,
        gate: LaneWritePauseGate,
        client: ClientQuicTransport,
        server: HostQuicServer,
        operation: @escaping @Sendable () async throws -> Void
    ) async -> NetworkAdapterError? {
        await withTaskGroup(of: NetworkAdapterError?.self) { group in
            group.addTask {
                do {
                    try await operation()
                    return nil
                } catch let error as NetworkAdapterError {
                    return error
                } catch {
                    return .connectionFailed("\(error)")
                }
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(700))
                return .connectionFailed(message)
            }
            let first = await group.next().flatMap(\.self)
            group.cancelAll()
            if first != .requestTimedOut {
                await releaseQuicTestResources(gate: gate, client: client, server: server)
            }
            return first
        }
    }
}

private extension MediaLaneIntegrationTests {
    func makeDualWSSPair() async throws -> DualWSSHarness {
        let keys = PairedMediaKeys()
        let server = HostDualWebSocketServer(hostStaticKey: keys.host, peerStore: keys.peerStore)
        let mediaGate = LaneWritePauseGate(pauseEveryWrite: true)
        let hostSentChannels = SentChannelRecorder()
        await server.setMediaWriteInterceptor { channel, payload, stream throws(NetworkAdapterError) in
            await mediaGate.pauseWriteIfArmed()
            hostSentChannels.append(channel)
            try await stream.sendBinaryMessage(payload)
        }
        let arbiter = await server.arbiter
        let bulkCounter = await installPingAndBulkHandler(on: arbiter)
        let port = try await server.listen(port: 0)
        let client = ClientDualWebSocketTransport(clientStaticKey: keys.client)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: keys.host.publicKey
        )
        try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        return DualWSSHarness(
            server: server,
            client: client,
            arbiter: arbiter,
            mediaGate: mediaGate,
            hostSentChannels: hostSentChannels,
            bulkCounter: bulkCounter
        )
    }

    private func makeQuicPair() async throws -> QuicHarness {
        let keys = PairedMediaKeys()
        let arbiter = HostSessionArbiter(hostStaticKey: keys.host, peerStore: keys.peerStore)
        let bulkCounter = await installPingAndBulkHandler(on: arbiter)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: keys.client)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: keys.host.publicKey)
        try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        return QuicHarness(server: server, client: client, arbiter: arbiter, bulkCounter: bulkCounter)
    }

    private func installPingAndBulkHandler(on arbiter: HostSessionArbiter) async -> AtomicIntCounter {
        let bulkCounter = AtomicIntCounter()
        await arbiter.setFrameHandler { sessionID, action, host in
            if case let .acceptControl(.ping(ts)) = action,
               let payload = try? ControlMessage.pong(timestampMs: ts).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            } else if case .acceptMedia(.acceptBulk) = action {
                bulkCounter.increment()
            }
        }
        return bulkCounter
    }

    private func sendBulkChunks(
        count: Int,
        send: (WireFrame) async throws -> Void
    ) async throws {
        let transferID = FileTransferID(UUID())
        for index in 0 ..< count {
            let chunk = try BulkFrame.chunk(
                FileChunk(
                    transferID: transferID,
                    offset: UInt64(index * 4096),
                    bytes: Data(repeating: UInt8(index + 1), count: 4096)
                )
            )
            try await send(WireFrame(channel: .bulk, payload: chunk.encode()))
        }
    }

    private func verifyControlPingRoundTrips(
        range: ClosedRange<UInt64>,
        send: (WireFrame) async throws -> Void,
        receive: () async throws -> WireFrame
    ) async throws {
        for ts in range {
            let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: ts).encode())
            try await send(ping)
            let pong = try await receive()
            #expect(pong.channel == .control)
            #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: ts))
        }
    }

    private func makeVideoFrame(sequence: UInt64, isKeyframe: Bool) throws -> WireFrame {
        let packet = try VideoFramePacket(
            sequence: sequence,
            timestampUs: sequence * 16666,
            codec: .hevc,
            isKeyframe: isKeyframe,
            width: 640,
            height: 360,
            payload: Data(repeating: UInt8(sequence & 0xFF), count: 1024)
        )
        return try WireFrame(channel: .video, payload: packet.encode())
    }

    private func makeAudioFrame(sequence: UInt64) throws -> WireFrame {
        let packet = try AudioFramePacket(
            sequence: sequence,
            timestampUs: sequence * 20000,
            codec: .opus,
            sampleRateHz: 48000,
            channelCount: 2,
            payload: Data(repeating: UInt8(sequence & 0xFF), count: 256)
        )
        return try WireFrame(channel: .audio, payload: packet.encode())
    }

    private func waitUntilMediaCondition(
        timeout: Duration = .seconds(3),
        condition: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }
}
