import CoreProtocol
import CryptoNoise
import Foundation
import Testing
@testable import NetworkAdapters

@Suite("The last picture on a full QUIC queue", .timeLimit(.minutes(1)))
struct QuicLastPictureTests {
    @Test("A picture waits for space and arrives after the pictures before it [control:quic-last-picture-waits]")
    func lastPictureWaitsForSpaceAndArrives() async throws {
        let rig = try await FullQueueRig()
        let lastPicture = Task { try await rig.send(4) }
        try await Task.sleep(for: .milliseconds(25))
        await rig.gate.releaseAll()
        try await lastPicture.value

        #expect(await rig.sequences(until: 4) == [1, 2, 3, 4])
        await rig.stop()
    }

    @Test("The end of a Session ends the wait of a picture [control:quic-wait-ends-with-session]")
    func endOfASessionEndsTheWait() async throws {
        let rig = try await FullQueueRig()
        let lastPicture = Task { try await rig.send(4) }
        try await Task.sleep(for: .milliseconds(25))
        try await rig.server.revokePeer(publicKey: rig.clientKey.publicKey)
        await #expect(throws: NetworkAdapterError.self) { try await lastPicture.value }
        await rig.stop()
    }

    @Test(
        "After the end of a surface, only the picture in the write leaves [control:quic-ended-surface]",
        arguments: [true, false]
    )
    func endedSurfaceLeavesTheQueue(endsFirst: Bool) async throws {
        let rig = try await FullQueueRig()
        let waiting = Task { try await rig.send(4) }
        try await Task.sleep(for: .milliseconds(25))
        if endsFirst {
            await rig.arbiter.endSurface(1, forSession: rig.sessionID)
            try await rig.send(5, isKeyframe: true, surfaceRevision: 2)
        } else {
            try await rig.send(5, isKeyframe: true, surfaceRevision: 2)
            await rig.arbiter.endSurface(1, forSession: rig.sessionID)
        }
        try await waiting.value
        try await rig.send(6, isKeyframe: true)
        await rig.gate.releaseAll()
        try await rig.send(7, surfaceRevision: 2)

        #expect(await rig.sequences(until: 7) == [1, 5, 7])
        await rig.stop()
    }
}

private struct FullQueueRig {
    let clientKey = NoisePrivateKey()
    let gate = LaneWritePauseGate()
    let arbiter: HostSessionArbiter
    let server: HostQuicServer
    let client: ClientQuicTransport
    let sessionID: UUID

    init() async throws {
        let hostKey = NoisePrivateKey()
        let peer = PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: InMemoryPeerStore(initialPeers: [peer]))
        server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        sessionID = try #require(await arbiter.waitForActiveSessionID())
        await arbiter.setControlWriteInterceptorForTesting { [gate] _, proceed throws(NetworkAdapterError) in
            await gate.pauseWriteIfArmed()
            try await proceed()
        }
        try await send(1, isKeyframe: true)
        #expect(await gate.waitUntilPaused())
        try await send(2)
        try await send(3)
    }

    func sequences(until last: UInt64) async -> [UInt64] {
        let deadline = Task {
            try await Task.sleep(for: .seconds(2))
            await client.close()
        }
        defer { deadline.cancel() }
        var sequences: [UInt64] = []
        while sequences.last != last, let frame = try? await client.receiveFrame() {
            guard frame.channel == .video, let packet = try? VideoFramePacket.decode(frame.payload) else {
                continue
            }
            sequences.append(packet.sequence)
        }
        return sequences
    }

    func send(_ sequence: UInt64, isKeyframe: Bool = false, surfaceRevision: UInt64 = 1) async throws {
        let packet = try VideoFramePacket(
            surfaceRevision: surfaceRevision,
            sequence: sequence,
            timestampUs: sequence * 16666,
            codec: .hevc,
            isKeyframe: isKeyframe,
            width: 640,
            height: 360,
            payload: Data(repeating: 1, count: 1024)
        )
        try await arbiter.sendFrame(WireFrame(channel: .video, payload: packet.encode()), forSession: sessionID)
    }

    func stop() async {
        await gate.releaseAll()
        await client.close()
        await server.stop()
    }
}
