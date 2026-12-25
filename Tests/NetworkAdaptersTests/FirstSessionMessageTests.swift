import CoreProtocol
import CryptoNoise
import Foundation
import Testing
@testable import NetworkAdapters

@Suite("The first message of a Session", .loopbackNetwork, .timeLimit(.minutes(1)))
struct FirstSessionMessageTests {
    enum Transport: CaseIterable {
        case quic
        case webSocket
    }

    @Test(
        "A Session with no first message ends after 15 seconds on each transport [control:silent-session-ends]",
        arguments: Transport.allCases
    )
    func silentSessionEnds(transport: Transport) async throws {
        let mac = try await LimitedMac.start()
        defer { mac.stop() }
        let phone = try await mac.connect(mac.firstPhone, over: transport)
        let silent = try #require(await mac.arbiter.waitForActiveSessionID())
        try await mac.clock.waitUntilPendingSleepCount(atLeast: 1)

        mac.clock.advance(by: .milliseconds(14999))
        #expect(mac.clock.pendingSleepCount == 1)
        #expect(await mac.arbiter.activeSessionID == silent)
        mac.clock.advance(by: .milliseconds(1))
        try await waitForNetworkTestCondition(label: "The Mac ends the silent Session") {
            await mac.arbiter.activeSessionID == nil
        }

        let nextPhone = try await mac.connect(mac.secondPhone, over: transport)
        _ = try #require(await mac.arbiter.waitForActiveSessionID())
        #expect(await mac.arbiter.activePeerPublicKey == mac.secondPhone.publicKey)
        await nextPhone.close()
        await phone.close()
    }

    @Test(
        "A first message in the last second keeps the Session, also after an hour [control:late-hello-stays]",
        arguments: Transport.allCases
    )
    func lateFirstMessageKeepsTheSession(transport: Transport) async throws {
        let mac = try await LimitedMac.start()
        defer { mac.stop() }
        let phone = try await mac.connect(mac.firstPhone, over: transport)
        let session = try #require(await mac.arbiter.waitForActiveSessionID())
        try await mac.clock.waitUntilPendingSleepCount(atLeast: 1)

        mac.clock.advance(by: .seconds(14))
        try await negotiateTestSession(on: mac.arbiter, send: phone.send, receive: phone.receive)
        mac.clock.advance(by: .seconds(3600))
        let later = try WireFrame(channel: .control, payload: ControlMessage.pong(timestampMs: 7).encode())
        try await mac.arbiter.sendFrame(later, forSession: session)
        #expect(try await phone.receive() == later)
        #expect(await mac.arbiter.activeSessionID == session)
        await phone.close()
    }

    @Test("A silent Session that comes back after a failed connection still ends [control:silent-session-back]")
    func silentSessionThatComesBackEnds() async throws {
        let mac = try await LimitedMac.start()
        defer { mac.stop() }
        let phone = try await mac.connect(mac.firstPhone, over: .quic)
        let silent = try #require(await mac.arbiter.waitForActiveSessionID())
        try await mac.clock.waitUntilPendingSleepCount(atLeast: 1)
        let (arbiter, clock) = (mac.arbiter, mac.clock)
        await arbiter.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            clock.advance(by: .seconds(15))
            try? await waitForNetworkTestCondition(label: "The limit waits for the new connection") {
                await arbiter.displacementWaiterCount(for: silent) == 1
            }
            throw .connectionClosed
        }

        await #expect(throws: NetworkAdapterError.self) {
            _ = try await mac.connect(mac.firstPhone, over: .quic)
        }

        try await waitForNetworkTestCondition(label: "The Mac ends the Session that came back") {
            await arbiter.activeSessionID == nil
        }
        await phone.close()
    }
}

private struct ConnectedPhone: Sendable {
    let send: @Sendable (WireFrame) async throws -> Void
    let receive: @Sendable () async throws -> WireFrame
    let close: @Sendable () async -> Void
}

private struct LimitedMac: Sendable {
    let hostKey: NoisePrivateKey
    let firstPhone: NoisePrivateKey
    let secondPhone: NoisePrivateKey
    let clock: ManualTestClock
    let arbiter: HostSessionArbiter
    private let quicServer: HostQuicServer
    private let webSocketServer: HostDualWebSocketServer
    private let quicPort: UInt16
    private let webSocketPort: UInt16

    static func start() async throws -> Self {
        let (hostKey, firstPhone, secondPhone) = (NoisePrivateKey(), NoisePrivateKey(), NoisePrivateKey())
        let clock = ManualTestClock()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [firstPhone, secondPhone].enumerated().map { index, key in
                PairedPeer(id: "\(index)", name: "iPhone", publicKey: key.publicKey, pairedAtUnixSeconds: 1000)
            }),
            controlHeartbeatPolicy: .disabled,
            firstSessionMessageLimit: FirstSessionMessageLimit(clock: clock)
        )
        let quicServer = HostQuicServer(arbiter: arbiter)
        let webSocketServer = HostDualWebSocketServer(arbiter: arbiter)
        return try await Self(
            hostKey: hostKey,
            firstPhone: firstPhone,
            secondPhone: secondPhone,
            clock: clock,
            arbiter: arbiter,
            quicServer: quicServer,
            webSocketServer: webSocketServer,
            quicPort: quicServer.listen(port: 0),
            webSocketPort: webSocketServer.listen(port: 0)
        )
    }

    func stop() {
        Task {
            await quicServer.stop()
            await webSocketServer.stop()
        }
    }

    func connect(
        _ key: NoisePrivateKey,
        over transport: FirstSessionMessageTests.Transport
    ) async throws -> ConnectedPhone {
        switch transport {
        case .quic:
            let client = ClientQuicTransport(clientStaticKey: key)
            _ = try await client.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
            return ConnectedPhone(send: client.sendFrame, receive: client.receiveFrame, close: client.close)
        case .webSocket:
            let client = ClientDualWebSocketTransport(clientStaticKey: key, heartbeatPolicy: .disabled)
            _ = try await client.connect(
                endpoint: DualWebSocketEndpoint(loopbackPort: webSocketPort),
                hostPublicKey: hostKey.publicKey
            )
            return ConnectedPhone(send: client.sendFrame, receive: client.receiveFrame, close: client.close)
        }
    }
}
