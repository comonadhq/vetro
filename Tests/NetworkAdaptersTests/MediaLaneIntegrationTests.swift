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
    private var armed = true
    private var paused = false
    private var pausedWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func pauseFirstWriteIfArmed() async {
        guard armed else {
            return
        }
        armed = false
        paused = true
        let waiter = pausedWaiter
        pausedWaiter = nil
        waiter?.resume()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if paused, !Task.isCancelled {
                    releaseWaiters.append(continuation)
                } else {
                    continuation.resume()
                }
            }
        } onCancel: {
            Task { await self.release() }
        }
    }

    func waitUntilPaused() async -> Bool {
        if paused {
            return true
        }
        await withCheckedContinuation { continuation in
            if paused {
                continuation.resume()
            } else {
                pausedWaiter = continuation
            }
        }
        return true
    }

    func release() {
        armed = false
        paused = false
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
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
                await harness.mediaGate.release()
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
        try await sendBulkChunks(count: 3, on: harness.client)
        try await verifyControlPingRoundTrips(range: 10 ... 14, on: harness.client)
        #expect(await waitUntilMediaCondition { harness.bulkCounter.current == 3 })

        let firstMediaTask = Task { try await harness.client.receiveFrame() }
        try await Task.sleep(for: .milliseconds(20))
        await harness.mediaGate.release()

        let firstMedia = try await firstMediaTask.value
        #expect(firstMedia.channel == .video)
        #expect(try VideoFramePacket.decode(firstMedia.payload).sequence == 1)

        if preQueueTailFrames {
            #expect(await waitUntilMediaCondition { await harness.client.queuedMediaFrameCount == 5 })
        }
        var tailVideoSeqs: [UInt64] = []
        var tailAudioSeqs: [UInt64] = []
        for _ in 0 ..< 5 {
            let frame = try await harness.client.receiveFrame()
            if frame.channel == .video {
                try tailVideoSeqs.append(VideoFramePacket.decode(frame.payload).sequence)
            } else if frame.channel == .audio {
                try tailAudioSeqs.append(AudioFramePacket.decode(frame.payload).sequence)
            }
        }
        #expect(tailVideoSeqs == [2])
        #expect(tailAudioSeqs == [1, 2, 3, 4])
        #expect(harness.hostSentChannels.snapshot() == [.video, .audio, .audio, .video, .audio, .audio])

        for seq in UInt64(100) ... 103 {
            try await harness.arbiter.sendFrame(makeAudioFrame(sequence: seq), forSession: sessionID)
        }
        #expect(await waitUntilMediaCondition { await harness.client.queuedMediaFrameCount == 4 })
        await harness.client.flushInboundAudio()
        #expect(await harness.client.queuedMediaFrameCount == 0)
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
            await writeGate.pauseFirstWriteIfArmed()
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
        await writeGate.release()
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

        try await sendBulkChunks(count: 4, on: harness.client)
        try await verifyControlPingRoundTrips(range: 88 ... 88, on: harness.client)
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
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey, writeTimeoutSeconds: 0.15)
        let gate = LaneWritePauseGate()
        defer {
            Task {
                await gate.release()
                await client.close()
                await server.stop()
            }
        }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        await client.setWriteInterceptorForTesting { _, proceed throws(NetworkAdapterError) in
            await gate.pauseFirstWriteIfArmed()
            try await proceed()
        }

        let chunk = try BulkFrame.chunk(
            FileChunk(transferID: FileTransferID(UUID()), offset: 0, bytes: Data(repeating: 0x11, count: 1024))
        )
        try await client.sendFrame(WireFrame(channel: .bulk, payload: chunk.encode()))
        #expect(await gate.waitUntilPaused())

        let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 99).encode())
        let controlError: NetworkAdapterError? = await withTaskGroup(of: NetworkAdapterError?.self) { group in
            group.addTask {
                do {
                    try await client.sendFrame(ping)
                    return nil
                } catch let error as NetworkAdapterError {
                    return error
                } catch {
                    return .connectionFailed("\(error)")
                }
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(700))
                return .connectionFailed("control send stalled past QUIC write deadline")
            }
            let first = await group.next().flatMap(\.self)
            group.cancelAll()
            if first != .requestTimedOut {
                await gate.release()
                await client.close()
                await server.stop()
            }
            return first
        }
        #expect(controlError == .requestTimedOut)
        await gate.release()
    }

    @Test(
        "S13: Stalled Host QUIC media write expires on writeTimeout and terminates session instead of blocking control"
    )
    func stalledHostQuicMediaWriteTimesOutAndFailsControlSend() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore, writeTimeoutSeconds: 0.15)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let gate = LaneWritePauseGate()
        defer {
            Task {
                await gate.release()
                await client.close()
                await server.stop()
            }
        }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let sessionID = try #require(await arbiter.waitForActiveSessionID())
        await arbiter.setControlWriteInterceptorForTesting { _, proceed throws(NetworkAdapterError) in
            await gate.pauseFirstWriteIfArmed()
            try await proceed()
        }

        try await arbiter.sendFrame(makeVideoFrame(sequence: 1, isKeyframe: true), forSession: sessionID)
        #expect(await gate.waitUntilPaused())

        let policyFrame = try WireFrame(channel: .control, payload: ControlMessage.setInputEnabled(false).encode())
        let controlError: NetworkAdapterError? = await withTaskGroup(of: NetworkAdapterError?.self) { group in
            group.addTask {
                do {
                    try await arbiter.sendFrame(policyFrame, forSession: sessionID)
                    return nil
                } catch let error as NetworkAdapterError {
                    return error
                } catch {
                    return .connectionFailed("\(error)")
                }
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(700))
                return .connectionFailed("Host control send stalled past QUIC write deadline")
            }
            let first = await group.next().flatMap(\.self)
            group.cancelAll()
            if first != .requestTimedOut {
                await gate.release()
                await client.close()
                await server.stop()
            }
            return first
        }
        #expect(controlError == .requestTimedOut)
        #expect(await waitUntilMediaCondition(timeout: .seconds(1)) { await arbiter.activeSessionID == nil })
        await gate.release()
    }
}

private extension MediaLaneIntegrationTests {
    func makeDualWSSPair() async throws -> DualWSSHarness {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostDualWebSocketServer(hostStaticKey: hostKey, peerStore: peerStore)
        let mediaGate = LaneWritePauseGate()
        let hostSentChannels = SentChannelRecorder()
        await server.setMediaWriteInterceptor { channel, payload, stream throws(NetworkAdapterError) in
            await mediaGate.pauseFirstWriteIfArmed()
            hostSentChannels.append(channel)
            try await stream.sendBinaryMessage(payload)
        }
        let arbiter = await server.arbiter
        let bulkCounter = await installPingAndBulkHandler(on: arbiter)
        let port = try await server.listen(port: 0)
        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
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
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let bulkCounter = await installPingAndBulkHandler(on: arbiter)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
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

    private func sendBulkChunks(count: Int, on client: ClientDualWebSocketTransport) async throws {
        let transferID = FileTransferID(UUID())
        for index in 0 ..< count {
            let chunk = try BulkFrame.chunk(
                FileChunk(
                    transferID: transferID,
                    offset: UInt64(index * 4096),
                    bytes: Data(repeating: UInt8(index + 1), count: 4096)
                )
            )
            try await client.sendFrame(WireFrame(channel: .bulk, payload: chunk.encode()))
        }
    }

    private func sendBulkChunks(count: Int, on client: ClientQuicTransport) async throws {
        let transferID = FileTransferID(UUID())
        for index in 0 ..< count {
            let chunk = try BulkFrame.chunk(
                FileChunk(
                    transferID: transferID,
                    offset: UInt64(index * 4096),
                    bytes: Data(repeating: UInt8(index + 1), count: 4096)
                )
            )
            try await client.sendFrame(WireFrame(channel: .bulk, payload: chunk.encode()))
        }
    }

    private func verifyControlPingRoundTrips(
        range: ClosedRange<UInt64>,
        on client: ClientDualWebSocketTransport
    ) async throws {
        for ts in range {
            let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: ts).encode())
            try await client.sendFrame(ping)
            let pong = try await client.receiveFrame()
            #expect(pong.channel == .control)
            #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: ts))
        }
    }

    private func verifyControlPingRoundTrips(
        range: ClosedRange<UInt64>,
        on client: ClientQuicTransport
    ) async throws {
        for ts in range {
            let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: ts).encode())
            try await client.sendFrame(ping)
            let pong = try await client.receiveFrame()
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
