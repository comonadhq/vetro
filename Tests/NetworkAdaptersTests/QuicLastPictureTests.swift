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

        let deadline = Task {
            try await Task.sleep(for: .seconds(2))
            await rig.client.close()
        }
        var sequences: [UInt64] = []
        while sequences.last != 4, let frame = try? await rig.client.receiveFrame() {
            try sequences.append(VideoFramePacket.decode(frame.payload).sequence)
        }
        deadline.cancel()
        #expect(sequences == [1, 2, 3, 4])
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

    func send(_ sequence: UInt64, isKeyframe: Bool = false) async throws {
        let packet = try VideoFramePacket(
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
