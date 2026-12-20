import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing

@Suite("HostSessionArbiter Remote Update Gate and Backwards-Compatible Revocation", .loopbackNetwork, .serialized)
struct HostRemoteUpdateArbiterTests {
    @Test(
        "Arbiter authorizes update with bit 9 and input enabled [control:arbiter-host-update-gate]",
        .timeLimit(.minutes(1))
    )
    func arbiterAuthorizesHostUpdateAndGatesLegacyPeers() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            defaultInputEnabled: true,
            controlHeartbeatPolicy: .disabled
        )
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let legacyClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await legacyClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let legacySessionID = try #require(await arbiter.waitForActiveSessionID())

        let legacyFeatures = ProtocolFeatureSet.v1Baseline.subtracting(.hostRemoteUpdate)
        let legacyHello = try ControlMessage.hello(
            HelloPayload(deviceName: "Old iPhone", supportsHEVC: true, features: legacyFeatures)
        ).encode()
        try await legacyClient.sendFrame(WireFrame(channel: .control, payload: legacyHello))
        try await waitForNetworkTestCondition {
            await arbiter.negotiatedFeatures(for: legacySessionID) == legacyFeatures
        }

        let legacyOutcome = await arbiter.tryAuthorizeHostUpdateForActiveSession(sessionID: legacySessionID) { true }
        #expect(legacyOutcome == .featureNotNegotiated)

        await arbiter.endActiveSession(sessionID: legacySessionID, reason: .hostUpdating)
        let legacyRevokeFrame = try await legacyClient.receiveFrame()
        #expect(try ControlMessage.decode(legacyRevokeFrame.payload) == .revokeSession(reason: .hostStopped))
        await legacyClient.close()
        try await waitForNetworkTestCondition { await arbiter.activeSessionID == nil }

        let modernClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await modernClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let modernSessionID = try #require(await arbiter.waitForActiveSessionID())
        let modernHello = try ControlMessage.hello(
            HelloPayload(deviceName: "Modern iPhone", supportsHEVC: true, features: .v1Baseline)
        ).encode()
        try await modernClient.sendFrame(WireFrame(channel: .control, payload: modernHello))
        try await waitForNetworkTestCondition {
            await arbiter.negotiatedFeatures(for: modernSessionID) == .v1Baseline
        }

        try await arbiter.setInputEnabled(false, forSession: modernSessionID)
        #expect(
            await arbiter.tryAuthorizeHostUpdateForActiveSession(sessionID: modernSessionID) { true } == .inputDisabled
        )

        try await arbiter.setInputEnabled(true, forSession: modernSessionID)
        #expect(
            await arbiter.tryAuthorizeHostUpdateForActiveSession(sessionID: modernSessionID) { nil } == .hostDisarmed
        )
        #expect(
            await arbiter.tryAuthorizeHostUpdateForActiveSession(sessionID: modernSessionID) { true } == .accepted
        )

        await arbiter.endActiveSession(sessionID: modernSessionID, reason: .hostUpdating)
        let modernRevokeFrame = try await modernClient.receiveFrame()
        #expect(try ControlMessage.decode(modernRevokeFrame.payload) == .revokeSession(reason: .hostUpdating))
        await modernClient.close()
    }

    @Test(
        "Arbiter atomically commits relaunch only for the active Session and blocks subsequent reconnects",
        .timeLimit(.minutes(1))
    )
    func arbiterAtomicallyCommitsRelaunchAndBlocksNewSessions() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            defaultInputEnabled: true,
            controlHeartbeatPolicy: .disabled
        )
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let firstClient = ClientQuicTransport(clientStaticKey: clientKey)
        let firstSessionID = try await connectNegotiatedClient(
            firstClient,
            port: port,
            hostPublicKey: hostKey.publicKey,
            arbiter: arbiter
        )

        #expect(await arbiter.tryCommitHostUpdateRelaunchForActiveSession(
            sessionID: firstSessionID,
            performIfAuthorized: { nil }
        ) == .hostDisarmed)

        let replacementClient = ClientQuicTransport(clientStaticKey: clientKey)
        let replacementSessionID = try await connectNegotiatedClient(
            replacementClient,
            port: port,
            hostPublicKey: hostKey.publicKey,
            arbiter: arbiter,
            replacing: firstSessionID
        )
        await firstClient.close()

        #expect(await arbiter.tryCommitHostUpdateRelaunchForActiveSession(
            sessionID: firstSessionID,
            performIfAuthorized: { true }
        ) == .sessionUnavailable)
        #expect(await arbiter.activeSessionID == replacementSessionID)

        #expect(await arbiter.tryCommitHostUpdateRelaunchForActiveSession(
            sessionID: replacementSessionID,
            performIfAuthorized: { true }
        ) == .accepted)

        await arbiter.endActiveSession(sessionID: replacementSessionID, reason: .hostUpdating)
        let revokeFrame = try await replacementClient.receiveFrame()
        #expect(try ControlMessage.decode(revokeFrame.payload) == .revokeSession(reason: .hostUpdating))
        await replacementClient.close()

        let prematureReconnect = ClientQuicTransport(clientStaticKey: clientKey)
        do {
            _ = try await prematureReconnect.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
            Issue.record("Old Host process must reject reconnects once update relaunch commits")
        } catch {
            #expect(await arbiter.activeSessionID == nil)
        }
        await prematureReconnect.close()
    }

    private func connectNegotiatedClient(
        _ client: ClientQuicTransport,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        arbiter: HostSessionArbiter,
        replacing priorSessionID: UUID? = nil
    ) async throws -> UUID {
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostPublicKey)
        try await waitForNetworkTestCondition {
            let active = await arbiter.activeSessionID
            return active != nil && active != priorSessionID
        }
        let sessionID = try #require(await arbiter.activeSessionID)
        let hello = try ControlMessage.hello(
            HelloPayload(deviceName: "Modern iPhone", supportsHEVC: true, features: .v1Baseline)
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: hello))
        try await waitForNetworkTestCondition {
            await arbiter.negotiatedFeatures(for: sessionID) == .v1Baseline
        }
        return sessionID
    }
}
