import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing

@Suite("Protocol v11 Handshake Confirmation and Arbiter Feature Negotiation", .loopbackNetwork)
struct ProtocolVersion11HandshakeTests {
    enum Request: CaseIterable {
        case display, windows, focus, virtualDisplay, bulk, input

        func example() throws -> (WireFrame, SessionAction) {
            let control: ControlMessage
            switch self {
            case .display:
                control = .selectDisplay(requestID: UUID(), displayID: 1)
            case .windows:
                control = .listWindows(requestID: UUID())
            case .focus:
                control = .focusWindow(requestID: UUID(), identity: nil)
            case .virtualDisplay:
                control = .configureVirtualDisplay(requestID: UUID(), request: nil)
            case .bulk:
                let cancel = BulkFrame.cancel(FileTransferID(UUID()), .cancelledByClient)
                return try (WireFrame(channel: .bulk, payload: cancel.encode()), .acceptMedia(.acceptBulk(cancel)))
            case .input:
                let move = try SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5))
                return try (WireFrame(channel: .input, payload: move.encode()), .acceptInput(move))
            }
            return try (WireFrame(channel: .control, payload: control.encode()), .acceptControl(control))
        }
    }

    @Test(
        "Host requires hello on each paired Session before dispatch [control:host-negotiation-required]",
        .serialized,
        .timeLimit(.minutes(1)),
        arguments: Request.allCases
    )
    func hostRequiresNegotiation(_ request: Request) async throws {
        let (frame, expected) = try request.example()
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

        for negotiate in [false, true] {
            let (actions, output) = AsyncStream<SessionAction>.makeStream()
            await arbiter.setSessionEventHandler { event in
                if case .disconnected = event { output.finish() }
            }
            await arbiter.setFrameHandler { _, action, _ in output.yield(action) }
            var received = actions.makeAsyncIterator()
            let client = ClientQuicTransport(clientStaticKey: clientKey)
            _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
            if negotiate {
                let hello = try await negotiateTestSession(
                    on: arbiter,
                    send: client.sendFrame,
                    receive: client.receiveFrame
                )
                try #require(await received.next() == .acceptControl(hello))
            } else {
                try #require(await arbiter.waitForActiveSessionID() != nil)
            }
            try await client.sendFrame(frame)
            let observed = await received.next()
            if negotiate {
                #expect(observed == expected)
            } else {
                #expect(observed == nil)
                #expect(await arbiter.activeSessionID == nil)
            }
            await client.close()
            try await waitForNetworkTestCondition { await arbiter.activeSessionID == nil }
        }
    }

    @Test("Frame grouping preserves actions and the first negotiation error [control:host-negotiation-order]")
    func negotiationOrder() throws {
        let ping = ControlMessage.ping(timestampMs: 45)
        let hello = ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true))
        let select = ControlMessage.selectDisplay(requestID: UUID(), displayID: 1)
        let first = try WireFrame(channel: .control, payload: ping.encode())
        let second = try WireFrame(channel: .control, payload: hello.encode())
        let third = try WireFrame(channel: .control, payload: select.encode())
        var host = SessionStateMachine(role: .host, requiresNegotiation: true)
        try host.completeHandshake(peerID: "iphone", inputEnabled: true)
        let start = SessionTrace(machine: host)
        for (middle, last) in [(second, third), (third, second)] {
            let result = start.accepting([first, middle, last])
            #expect(start.accepting([]).accepting([first, middle, last]) == result)
            #expect(result.accepting([]) == result)
            #expect(start.accepting([first, middle]).accepting([last]) == result)
            #expect(start.accepting([first]).accepting([middle, last]) == result)
            if middle == second {
                #expect(result.actions == [.acceptControl(ping), .acceptControl(hello), .acceptControl(select)])
                #expect(result.error == nil)
                #expect(result.machine.negotiatedFeatures == .v1Baseline)
            } else {
                #expect(result.actions == [.acceptControl(ping)])
                #expect(result.error == .invalidState(expected: "negotiated", actual: "awaitingNegotiation"))
                #expect(result.machine == host)
            }
        }
    }

    private struct SessionTrace: Equatable {
        var machine: SessionStateMachine
        var actions: [SessionAction] = []
        var error: ProtocolError?

        func accepting(_ frames: [WireFrame]) -> Self {
            guard error == nil else { return self }
            var next = self
            do {
                for frame in frames {
                    try next.actions.append(next.machine.handleIncomingFrame(frame))
                }
            } catch {
                next.error = error
            }
            return next
        }
    }

    @Test("HandshakeConfirmation rejects v10 readiness tags and accepts v11 tags [control:proto-v11-handshake-gate]")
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
        "HostSessionArbiter intersects features over loopback QUIC [control:proto-arbiter-feature-negotiation]"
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
