import CoreProtocol
import CryptoNoise
import Foundation
import Testing
@testable import NetworkAdapters

@Suite("The Tunnel Keeps No Picture of an Ended Surface", .loopbackNetwork, .timeLimit(.minutes(1)))
struct EndedSurfaceWebSocketTests {
    @Test("An ended surface leaves the slot, and a late picture takes no place [control:wss-ended-surface]")
    func endedSurfaceLeavesTheSlot() async throws {
        let channel = try makeLooseMediaChannel()
        try await channel.enqueueMediaFrame(picture(sequence: 1, surfaceRevision: 1))
        let before = await channel.congestionSample().pendingMediaFrames
        await channel.endSurface(1)
        let after = await channel.congestionSample()
        try await channel.enqueueMediaFrame(picture(sequence: 2, surfaceRevision: 2))
        try await channel.enqueueMediaFrame(picture(sequence: 3, surfaceRevision: 1))
        await channel.endSurface(1)
        let last = await channel.congestionSample()

        #expect(before == 1)
        #expect(after.pendingMediaFrames == 0)
        #expect(last.pendingMediaFrames == 1)
        #expect([after.droppedMediaFrames, last.droppedMediaFrames] == [0, 0])
    }

    @Test("An ended surface leaves the tunnel queue of its Session [control:wss-ended-surface-session]")
    func endedSurfaceLeavesTheTunnelQueue() async throws {
        let harness = try await MediaLaneIntegrationTests().makeDualWSSPair()
        defer {
            Task {
                await harness.mediaGate.releaseAll()
                await harness.client.close()
                await harness.server.stop()
            }
        }
        let sessionID = try #require(await harness.arbiter.waitForActiveSessionID())
        try await harness.arbiter.sendFrame(picture(sequence: 1, surfaceRevision: 1), forSession: sessionID)
        #expect(await harness.mediaGate.waitUntilPaused())
        try await harness.arbiter.sendFrame(picture(sequence: 2, surfaceRevision: 1), forSession: sessionID)
        let before = await harness.arbiter.tunnelCongestion(forSession: sessionID)?.pendingMediaFrames

        await harness.arbiter.endSurface(1, forSession: sessionID)

        let after = await harness.arbiter.tunnelCongestion(forSession: sessionID)?.pendingMediaFrames
        #expect([before, after] == [1, 0])
    }

    private func picture(sequence: UInt64, surfaceRevision: UInt64) throws -> WireFrame {
        try WireFrame(channel: .video, payload: VideoFramePacket(
            surfaceRevision: surfaceRevision,
            sequence: sequence,
            timestampUs: sequence,
            codec: .hevc,
            isKeyframe: true,
            width: 64,
            height: 64,
            payload: Data([1])
        ).encode())
    }
}

func makeLooseMediaChannel() throws -> DualWebSocketMediaChannel {
    let hostKey = NoisePrivateKey()
    let clientKey = NoisePrivateKey()
    var initHS = try HandshakeState(
        pattern: .ik,
        role: .initiator,
        localStatic: clientKey,
        remoteStatic: hostKey.publicKey,
        prologue: HostDualWebSocketServer.protocolPrologue
    )
    var respHS = try HandshakeState(
        pattern: .ik,
        role: .responder,
        localStatic: hostKey,
        remoteStatic: nil,
        prologue: HostDualWebSocketServer.protocolPrologue
    )
    let m1 = try initHS.writeMessage()
    _ = try respHS.readMessage(m1)
    let m2 = try respHS.writeMessage()
    _ = try initHS.readMessage(m2)
    let respFin = try respHS.finalizeDualWebSocket(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)

    return DualWebSocketMediaChannel(
        sessionID: UUID(),
        mediaTransport: respFin.mediaSubsession.mediaSession
    )
}
