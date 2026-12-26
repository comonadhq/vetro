#if os(macOS)
    import CoreProtocol
    import CryptoNoise
    import Foundation
    import Synchronization
    import Testing
    import TransportCore
    @testable import NetworkAdapters

    @Suite("The voice of the phone on its way to the Mac", .loopbackNetwork)
    struct PhoneVoiceDispatchTests {
        @Test(
            "A slow request holds no voice back, and the voice keeps its order [control:mic-dispatch]",
            .timeLimit(.minutes(1))
        )
        func voicePassesASlowRequest() async throws {
            let hostKey = NoisePrivateKey()
            let clientKey = NoisePrivateKey()
            let peerStore = InMemoryPeerStore()
            try await peerStore.savePeer(
                PairedPeer(id: "phone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
            )
            let features = ProtocolFeatureSet.v1Baseline.union(.microphone)
            let arbiter = HostSessionArbiter(
                hostStaticKey: hostKey,
                peerStore: peerStore,
                defaultInputEnabled: true,
                localProtocolFeatures: features
            )
            let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
            let port = try await server.listen(port: 0)
            let (slowRequest, end) = AsyncStream.makeStream(of: Void.self)
            let isBusy = Mutex(false)
            let heard = Mutex<[UInt64]>([])
            await arbiter.setFrameHandler { _, action, _ in
                switch action {
                case .acceptControl(.clientActivity):
                    isBusy.withLock { $0 = true }
                    for await _ in slowRequest {}
                    isBusy.withLock { $0 = false }
                case let .acceptMedia(.acceptAudio(packet)):
                    heard.withLock { $0.append(packet.sequence) }
                default:
                    break
                }
            }
            let phone = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .disabled)
            _ = try await phone.connect(
                endpoint: DualWebSocketEndpoint(loopbackPort: port),
                hostPublicKey: hostKey.publicKey
            )
            let hello = HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features)
            for message in [ControlMessage.hello(hello), .clientActivity(.foreground)] {
                try await phone.sendFrame(WireFrame(channel: .control, payload: message.encode()))
            }
            try await wait { isBusy.withLock { $0 } }
            for sequence in UInt64(0) ..< 4 {
                let packet = try AudioFramePacket.voice(sequence: sequence, timestampUs: 0, payload: Data([1]))
                try await phone.sendFrame(WireFrame(channel: .audio, payload: packet.encode()))
                try await wait { heard.withLock { $0.count } == Int(sequence) + 1 }
            }
            #expect(isBusy.withLock { $0 })
            #expect(heard.withLock { $0 } == [0, 1, 2, 3])
            end.finish()
            await phone.close()
            await server.stop()
        }

        private func wait(until isTrue: () -> Bool) async throws {
            while !isTrue() {
                try await Task.sleep(for: .milliseconds(5))
            }
        }
    }
#endif
