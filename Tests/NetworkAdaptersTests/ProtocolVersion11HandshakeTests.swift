import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing

@Suite("Protocol v11 Handshake Confirmation and Arbiter Feature Negotiation")
struct ProtocolVersion11HandshakeTests {
    @Test("HandshakeConfirmation rejects v10 readiness tags and accepts v11 tags [control:proto-v11-version-gate]")
    func handshakeConfirmationRejectsV10AndAcceptsV11() throws {
        #expect(HandshakeConfirmation.serverReadyTag == Data("vetro-ready-v11".utf8))
        #expect(HandshakeConfirmation.mediaReadyTag == Data("vetro-media-ready-v11".utf8))
        #expect(HandshakeConfirmation.mediaProbeReadyTag == Data("vetro-media-probe-ok-v11".utf8))

        try HandshakeConfirmation.verifyServerTag(
            HandshakeConfirmation.serverReadyTag,
            expected: HandshakeConfirmation.serverReadyTag,
            versionPrefix: HandshakeConfirmation.serverReadyPrefix
        )
        try HandshakeConfirmation.verifyServerTag(
            HandshakeConfirmation.mediaReadyTag,
            expected: HandshakeConfirmation.mediaReadyTag,
            versionPrefix: HandshakeConfirmation.mediaReadyPrefix
        )
        try HandshakeConfirmation.verifyServerTag(
            HandshakeConfirmation.mediaProbeReadyTag,
            expected: HandshakeConfirmation.mediaProbeReadyTag,
            versionPrefix: HandshakeConfirmation.mediaProbeReadyPrefix
        )

        #expect(throws: NetworkAdapterError.protocolViolation(.unsupportedProtocolVersion(10))) {
            try HandshakeConfirmation.verifyServerTag(
                Data("vetro-ready-v10".utf8),
                expected: HandshakeConfirmation.serverReadyTag,
                versionPrefix: HandshakeConfirmation.serverReadyPrefix
            )
        }
        #expect(throws: NetworkAdapterError.protocolViolation(.unsupportedProtocolVersion(10))) {
            try HandshakeConfirmation.verifyServerTag(
                Data("vetro-media-ready-v10".utf8),
                expected: HandshakeConfirmation.mediaReadyTag,
                versionPrefix: HandshakeConfirmation.mediaReadyPrefix
            )
        }
        #expect(throws: NetworkAdapterError.protocolViolation(.unsupportedProtocolVersion(10))) {
            try HandshakeConfirmation.verifyServerTag(
                Data("vetro-media-probe-ok-v10".utf8),
                expected: HandshakeConfirmation.mediaProbeReadyTag,
                versionPrefix: HandshakeConfirmation.mediaProbeReadyPrefix
            )
        }
    }

    @Test(
        "HostSessionArbiter intersects local and peer features over loopback QUIC [control:proto-feature-negotiation]"
    )
    func arbiterNegotiatesFeaturesAndRejectsSecondHelloOverQUIC() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let futureHostOnly = ProtocolFeatureSet(rawValue: UInt64(1) << 12)
        let sharedFuture = ProtocolFeatureSet(rawValue: UInt64(1) << 15)
        let hostFeatures = ProtocolFeatureSet.v1Baseline.union(futureHostOnly).union(sharedFuture)
        let clientFeatures = ProtocolFeatureSet.v1Baseline.union(sharedFuture)
        let expected = ProtocolFeatureSet.v1Baseline.union(sharedFuture)

        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            defaultInputEnabled: true,
            controlHeartbeatPolicy: .disabled,
            localProtocolFeatures: hostFeatures
        )
        let server = HostQuicServer(arbiter: arbiter, configuration: HostQuicConfiguration(hostName: "Studio"))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }

        let sessionID = try #require(await waitForActiveSessionID(on: arbiter))
        #expect(await arbiter.negotiatedFeatures(for: sessionID) == nil)

        let helloBytes = try ControlMessage.hello(
            HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: clientFeatures)
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: helloBytes))

        try await waitUntilArbiterCondition {
            await arbiter.negotiatedFeatures(for: sessionID) == expected
        }
        #expect(await arbiter.negotiatedFeatures(for: sessionID) == expected)

        let duplicateHello = try ControlMessage.hello(
            HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: [])
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: duplicateHello))
        try await waitUntilArbiterCondition {
            await arbiter.activeSessionID == nil
        }
        #expect(await arbiter.negotiatedFeatures(for: sessionID) == nil)
    }

    private func waitForActiveSessionID(on arbiter: HostSessionArbiter) async -> UUID? {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if let sessionID = await arbiter.activeSessionID {
                return sessionID
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    private func waitUntilArbiterCondition(
        _ condition: @escaping @Sendable () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while await !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(await condition())
    }
}
