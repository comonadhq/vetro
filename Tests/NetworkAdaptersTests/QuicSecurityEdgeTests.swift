import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("QUIC Security, Concurrency, and Frame-Boundary Regression Suite")
struct QuicSecurityEdgeTests {
    @Test("Concurrent receiveFrame and sendFrame preserve Noise sendNonce across suspension")
    func concurrentReceiveAndSendPreservesSendNonce() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        await installPingEcho(on: server)
        let port = try await server.listen(port: 0)

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)

        let receiveTask = Task {
            try await client.receiveFrame()
        }
        try await Task.sleep(for: .milliseconds(25))

        let ping1 = try ControlMessage.ping(timestampMs: 1001).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: ping1))
        let pong1 = try await receiveTask.value
        #expect(try ControlMessage.decode(pong1.payload) == .pong(timestampMs: 1001))

        let ping2 = try ControlMessage.ping(timestampMs: 1002).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: ping2))
        let pong2 = try await client.receiveFrame()
        #expect(try ControlMessage.decode(pong2.payload) == .pong(timestampMs: 1002))

        await client.close()
        await server.stop()
    }

    @Test("Maximum-size 4 MiB video WireFrame round-trips encrypted over loopback QUIC")
    func maxSizeVideoFrameRoundTripsOverQuic() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let receivedCount = Mutex<Int>(0)
        await server.setFrameHandler { action, host in
            if case .acceptMediaFrame(.video) = action {
                receivedCount.withLock { $0 += 1 }
                if let payload = try? ControlMessage.pong(timestampMs: 4096).encode(),
                   let ack = try? WireFrame(channel: .control, payload: payload) {
                    try? await host.sendFrame(ack)
                }
            }
        }
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)

        let maxVideoPayload = Data(repeating: 0xAB, count: ChannelKind.video.maxPayloadBytes)
        try await client.sendFrame(WireFrame(channel: .video, payload: maxVideoPayload))
        let ackFrame = try await client.receiveFrame()
        #expect(try ControlMessage.decode(ackFrame.payload) == .pong(timestampMs: 4096))
        #expect(receivedCount.withLock { $0 } == 1)

        await client.close()
        await server.stop()
    }

    func installPingEcho(on server: HostQuicServer) async {
        await server.setFrameHandler { action, host in
            if case let .acceptControl(.ping(timestampMs)) = action,
               let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame)
            }
        }
    }
}
