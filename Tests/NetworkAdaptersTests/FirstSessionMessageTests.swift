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

    enum LostPlace: CaseIterable {
        case beforeTheLoop
        case duringTheConnectedEvent
    }

    @Test(
        "A Session that came back before its first read still ends [control:unread-session-back]",
        arguments: LostPlace.allCases
    )
    func unreadSessionThatComesBackEnds(lostPlace: LostPlace) async throws {
        let mac = try await LimitedMac.start()
        defer { mac.stop() }
        let (arbiter, clock) = (mac.arbiter, mac.clock)
        let route = await mac.directRoute()
        let older = try mac.directChannel(stalledSend: nil)
        let newer = try mac.directChannel(stalledSend: 2)
        let session = try #require(try await arbiter.authenticateClientMessage(
            .reconnect(noiseMessage1: older.noiseMessage1), routeContext: route, on: older
        ).session)
        let connectedEvent = FrameStallGate()
        await arbiter.setSessionEventHandler { event in
            if case .connected = event {
                await connectedEvent.enterAndBlock()
            }
        }
        let startReading = { Task { await arbiter.runActiveSessionLoop(session: session, on: older) } }
        let earlyReading = lostPlace == .duringTheConnectedEvent ? startReading() : nil
        if earlyReading != nil {
            try await waitForNetworkTestCondition(label: "The Mac app learns of the Session") {
                await connectedEvent.didEnter
            }
        }
        let connecting = Task {
            try? await arbiter.authenticateClientMessage(
                .reconnect(noiseMessage1: newer.noiseMessage1), routeContext: route, on: newer
            )
        }
        try await waitForNetworkTestCondition(label: "The new connection takes the place") {
            await newer.sendCount == 2
        }

        let reading = earlyReading ?? startReading()
        await connectedEvent.release()
        try? await waitForNetworkTestCondition(label: "The older Session waits") {
            await arbiter.displacementWaiterCount(for: session.sessionID) == 1
        }
        await newer.close()
        _ = await connecting.value
        #expect(await arbiter.activeSessionID == session.sessionID)
        try? await waitForNetworkTestCondition(label: "The limit of the older Session starts") {
            clock.pendingSleepCount == 1
        }
        clock.advance(by: .seconds(15))

        try await waitForNetworkTestCondition(label: "The Mac ends the unread Session that came back") {
            await arbiter.activeSessionID == nil
        }
        #expect(await older.isClosed)
        await reading.value
    }

    @Test("A tunnel Session that comes back still ends when its phone is silent [control:heartbeat-comes-back]")
    func heartbeatComesBack() async throws {
        let mac = try await LimitedMac.start(
            controlHeartbeatPolicy: ControlHeartbeatPolicy(interval: .milliseconds(150), timeout: .milliseconds(300))
        )
        defer { mac.stop() }
        let arbiter = mac.arbiter
        let route = await mac.directRoute(over: .cloudflareNamedTunnel)
        let older = try mac.directChannel(stalledSend: nil, over: .cloudflareNamedTunnel)
        let newer = try mac.directChannel(stalledSend: 2, over: .cloudflareNamedTunnel)
        let session = try #require(try await arbiter.authenticateClientMessage(
            .reconnect(noiseMessage1: older.noiseMessage1), routeContext: route, on: older
        ).session)
        let reading = Task { await arbiter.runActiveSessionLoop(session: session, on: older) }
        try await waitForNetworkTestCondition(label: "The heartbeat of the older Session starts") {
            await arbiter.sessionHeartbeats[session.sessionID] != nil
        }
        let connecting = Task {
            try? await arbiter.authenticateClientMessage(
                .reconnect(noiseMessage1: newer.noiseMessage1), routeContext: route, on: newer
            )
        }
        try await waitForNetworkTestCondition(label: "The new connection stops the heartbeat") {
            await arbiter.sessionHeartbeats[session.sessionID] == nil
        }

        await newer.close()
        _ = await connecting.value
        #expect(await arbiter.activeSessionID == session.sessionID)

        try await waitForNetworkTestCondition(timeout: .seconds(8), label: "The heartbeat ends the silent Session") {
            await arbiter.activeSessionID == nil
        }
        #expect(await older.isClosed)
        await reading.value
    }
}

private extension AuthenticatedPeer {
    var session: AuthenticatedPeerSession? {
        if case let .session(session) = self { session } else { nil }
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

    static func start(controlHeartbeatPolicy: ControlHeartbeatPolicy = .disabled) async throws -> Self {
        let (hostKey, firstPhone, secondPhone) = (NoisePrivateKey(), NoisePrivateKey(), NoisePrivateKey())
        let clock = ManualTestClock()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [firstPhone, secondPhone].enumerated().map { index, key in
                PairedPeer(id: "\(index)", name: "iPhone", publicKey: key.publicKey, pairedAtUnixSeconds: 1000)
            }),
            controlHeartbeatPolicy: controlHeartbeatPolicy,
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

    func directRoute(over transportKind: PeerTransportKind = .localNetwork) async -> PeerRouteContext {
        let listenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: listenerID)
        return PeerRouteContext(
            listenerID: listenerID,
            acceptedEpoch: 1,
            transportKind: transportKind,
            remoteAddress: nil,
            tailscalePeerIdentity: nil,
            tailscaleLocalAPIGeneration: nil,
            requiresQuickTunnelApproval: false
        )
    }

    func directChannel(
        stalledSend: Int?,
        over transportKind: PeerTransportKind = .localNetwork
    ) throws -> StalledHandshakeChannel {
        try StalledHandshakeChannel(
            clientKey: firstPhone,
            hostPublicKey: hostKey.publicKey,
            confirmationTag: HandshakeConfirmation.clientTag,
            stalledSend: stalledSend,
            transportKind: transportKind
        )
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
