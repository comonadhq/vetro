import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Short Authenticated Noise Power Actions")
struct ShortNoisePowerActionTests {
    @Test("Wire codec isolates mode 0x04 and enforces protocol 11")
    func wireCodecAndConfirmationTags() throws {
        #expect(ProtocolFeatureSet.v1Baseline.contains(.shortNoisePowerAction))
        #expect(HandshakeWireMode.powerAction.rawValue == 0x04)
        #expect(HandshakeConfirmation.powerActionClientTag == Data("vetro-power-confirm-v1".utf8))
        #expect(HandshakeConfirmation.powerActionReadyTag == Data("vetro-power-ready-v11".utf8))

        let sample = Data([0xAA, 0xBB, 0xCC, 0xDD])
        let wire = try HandshakeClientMessage.powerAction(noiseMessage1: sample).encode()
        #expect(wire.first == 0x04)
        #expect(try HandshakeClientMessage.decode(wire) == .powerAction(noiseMessage1: sample))

        try HandshakeConfirmation.verifyServerTag(
            HandshakeConfirmation.powerActionReadyTag,
            expected: HandshakeConfirmation.powerActionReadyTag,
            versionPrefix: HandshakeConfirmation.powerActionReadyPrefix
        )
        #expect(throws: NetworkAdapterError.protocolViolation(.unsupportedProtocolVersion(10))) {
            try HandshakeConfirmation.verifyServerTag(
                Data("vetro-power-ready-v10".utf8),
                expected: HandshakeConfirmation.powerActionReadyTag,
                versionPrefix: HandshakeConfirmation.powerActionReadyPrefix
            )
        }
    }

    @Test("QUIC Lock and Sleep preserve an active Session [control:short-noise-power-action]")
    func quicLockAndSleepPreserveActiveSession() async throws {
        let hostKey = NoisePrivateKey()
        let activeClientKey = NoisePrivateKey()
        let quickClientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "ipad", name: "iPad", publicKey: activeClientKey.publicKey, pairedAtUnixSeconds: 1000),
            PairedPeer(id: "iphone", name: "iPhone", publicKey: quickClientKey.publicKey, pairedAtUnixSeconds: 1001)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled
        )
        let receivedActions = Mutex<[PowerActionKind]>([])
        await arbiter.setPowerActionHandler { request in
            #expect(await request.isStillAuthorized())
            receivedActions.withLock { $0.append(request.action) }
            let status: PowerActionStatus = request.action == .lock ? .done : .refusedViewOnly
            return PowerActionResult(requestID: request.requestID, action: request.action, status: status)
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let activeClient = ClientQuicTransport(clientStaticKey: activeClientKey)
        _ = try await activeClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await activeClient.close() } }
        _ = try await negotiateTestSession(
            on: arbiter,
            send: activeClient.sendFrame,
            receive: activeClient.receiveFrame
        )
        let originalSessionID = try #require(await arbiter.activeSessionID)

        let lockID = UUID()
        let quickClient = ClientQuicTransport(clientStaticKey: quickClientKey)
        let lockResult = try await quickClient.sendPowerAction(
            .lock,
            requestID: lockID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(lockResult == PowerActionResult(requestID: lockID, action: .lock, status: .done))
        #expect(await arbiter.activeSessionID == originalSessionID)

        let sleepID = UUID()
        let sleepResult = try await quickClient.sendPowerAction(
            .sleep,
            requestID: sleepID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(sleepResult == PowerActionResult(requestID: sleepID, action: .sleep, status: .refusedViewOnly))
        #expect(await arbiter.activeSessionID == originalSessionID)
        #expect(receivedActions.withLock { $0 } == [.lock, .sleep])
    }

    @Test("Dual-WSS power action opens 0 media sockets and preserves active Session")
    func dualWebSocketPowerActionOpensZeroMediaSockets() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled
        )
        await arbiter.setPowerActionHandler { request in
            PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let server = HostDualWebSocketServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)

        let sessionClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        _ = try await sessionClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await sessionClient.close() } }
        _ = try await negotiateTestSession(
            on: arbiter,
            send: sessionClient.sendFrame,
            receive: sessionClient.receiveFrame
        )
        let originalSessionID = try #require(await arbiter.activeSessionID)

        let quickClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        let requestID = UUID()
        let result = try await quickClient.sendPowerAction(
            .lock,
            requestID: requestID,
            endpoint: endpoint,
            hostPublicKey: hostKey.publicKey
        )
        #expect(result == PowerActionResult(requestID: requestID, action: .lock, status: .done))
        #expect(await quickClient.openedMediaSocketCountForTesting == 0)
        #expect(await arbiter.activeSessionID == originalSessionID)
    }

    @Test("Unauthorized, revoked, and non-power frames run 0 Host power calls")
    func unauthorizedRevokedAndNonPowerFramesRunZeroCalls() async throws {
        let hostKey = NoisePrivateKey()
        let pairedKey = NoisePrivateKey()
        let strangerKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "paired", name: "iPhone", publicKey: pairedKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled
        )
        let powerCallCount = Mutex(0)
        let sessionFrameCount = Mutex(0)
        await arbiter.setPowerActionHandler { request in
            powerCallCount.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        await arbiter.setFrameHandler { _, _, _ in sessionFrameCount.withLock { $0 += 1 } }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let stranger = ClientQuicTransport(clientStaticKey: strangerKey)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await stranger.sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey
            )
        }
        for frame in try makeForbiddenPowerActionFrames() {
            let outcome = await sendRawPowerActionFrame(
                frame,
                clientKey: pairedKey,
                hostPublicKey: hostKey.publicKey,
                port: port
            )
            #expect(outcome == false)
        }
        try await arbiter.revokePeer(publicKey: pairedKey.publicKey)
        let revokedClient = ClientQuicTransport(clientStaticKey: pairedKey)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await revokedClient.sendPowerAction(
                .sleep,
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey
            )
        }
        #expect(powerCallCount.withLock { $0 } == 0)
        #expect(sessionFrameCount.withLock { $0 } == 0)
    }
}

extension ShortNoisePowerActionTests {
    @Test("Older protocol 11 Host reports unsupported while wrong key fails auth")
    func olderProtocol11HostDetectionAndWrongKeyIsolation() async throws {
        let hostKey = NoisePrivateKey()
        let wrongHostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let legacyFeatures = ProtocolFeatureSet.v1Baseline.subtracting(.shortNoisePowerAction)
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled,
            localProtocolFeatures: legacyFeatures
        )
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }

        let wssServer = HostDualWebSocketServer(arbiter: arbiter)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)

        let quicClient = ClientQuicTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.hostDoesNotSupportQuickPower) {
            _ = try await quicClient.sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostKey.publicKey
            )
        }
        await #expect(throws: NetworkAdapterError.noise(.authenticationFailed)) {
            _ = try await quicClient.sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: wrongHostKey.publicKey
            )
        }

        let wssClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.hostDoesNotSupportQuickPower) {
            _ = try await wssClient.sendPowerAction(
                .lock,
                endpoint: wssEndpoint,
                hostPublicKey: hostKey.publicKey
            )
        }
        #expect(await wssClient.openedMediaSocketCountForTesting == 0)
    }

    @Test(
        "ShortPowerActionClient stops after first Host reply"
    )
    func shortPowerActionClientStopsAfterFirstReplyAndEnforcesTierGating() async {
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.50", port: 51100)
        let tunnelRoute = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let attempted = Mutex<[String]>([])
        let requestID = UUID()

        let stopAfterFirst = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { request, host, _ throws(NetworkAdapterError) in
                attempted.withLock { $0.append("quic:\(host)") }
                return PowerActionResult(requestID: request.requestID, action: request.action, status: .refusedViewOnly)
            },
            sendDualWSS: { _, route, _ throws(NetworkAdapterError) in
                attempted.withLock { $0.append("wss:\(route.canonicalString)") }
                throw .connectionClosed
            }
        )
        let firstOutcome = await stopAfterFirst.sendPowerAction(
            .lock,
            requestID: requestID,
            routes: [lanRoute, tunnelRoute],
            hostPublicKey: hostKey,
            hostAllowance: .personal
        )
        #expect(
            firstOutcome == .completed(
                result: PowerActionResult(requestID: requestID, action: .lock, status: .refusedViewOnly),
                route: lanRoute
            )
        )
        #expect(attempted.withLock { $0 } == ["quic:192.168.1.50"])
    }

    @Test(
        "ShortPowerActionClient blocks Free tunnel and falls back on Personal"
    )
    func shortPowerActionClientTierBlockAndFallback() async {
        let hostKey = NoisePrivateKey().publicKey
        let lanRoute = TransportRoute.localNetwork(host: "192.168.1.50", port: 51100)
        let tunnelRoute = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let remoteCalls = Mutex(0)
        let requestID = UUID()

        let freeClient = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { _, _, _ throws(NetworkAdapterError) in throw .connectionFailed("LAN unreachable") },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in
                remoteCalls.withLock { $0 += 1 }
                throw .connectionClosed
            }
        )
        let freeOutcome = await freeClient.sendPowerAction(
            .sleep,
            routes: [tunnelRoute],
            hostPublicKey: hostKey,
            hostAllowance: .free(.included)
        )
        #expect(freeOutcome == .tierRestricted(.cloudflareTunnel))
        #expect(remoteCalls.withLock { $0 } == 0)

        let fallbackClient = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { _, _, _ throws(NetworkAdapterError) in throw .connectionFailed("LAN unreachable") },
            sendDualWSS: { request, _, _ throws(NetworkAdapterError) in
                PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
            }
        )
        let fallbackOutcome = await fallbackClient.sendPowerAction(
            .sleep,
            requestID: requestID,
            routes: [lanRoute, tunnelRoute],
            hostPublicKey: hostKey,
            hostAllowance: .personal
        )
        #expect(
            fallbackOutcome == .completed(
                result: PowerActionResult(requestID: requestID, action: .sleep, status: .done),
                route: tunnelRoute
            )
        )
    }

    @Test("QUIC sendPowerAction on connected transport keeps active Session open")
    func quicSendPowerActionKeepsConnectedSessionOpen() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled
        )
        await arbiter.setPowerActionHandler { request in
            PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }
        _ = try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        let originalSessionID = try #require(await arbiter.activeSessionID)

        let lockID = UUID()
        let result = try await client.sendPowerAction(
            .lock,
            requestID: lockID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(result == PowerActionResult(requestID: lockID, action: .lock, status: .done))
        #expect(await client.isConnected)
        #expect(await arbiter.activeSessionID == originalSessionID)
        let pingFrame = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 42).encode())
        try await client.sendFrame(pingFrame)
    }

    @Test("Lost reply after submission stops fallback on QUIC and Dual-WSS")
    func lostReplyAfterSubmissionStopsFallback() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled
        )
        let hostHandlerCalls = Mutex(0)
        await arbiter.setPowerActionHandler { request in
            hostHandlerCalls.withLock { $0 += 1 }
            try? await Task.sleep(for: .milliseconds(400))
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }

        let wssServer = HostDualWebSocketServer(arbiter: arbiter)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)

        let attempted = Mutex<[String]>([])
        let lanRoute = TransportRoute.localNetwork(host: "mac.local", port: quicPort)
        let tunnelRoute = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let client = ShortPowerActionClient(
            hostAddressResolver: { _ in ["127.0.0.1", "127.0.0.1"] },
            sendQUIC: { request, host, port throws(NetworkAdapterError) in
                attempted.withLock { $0.append("quic:\(host)") }
                let transport = ClientQuicTransport(clientStaticKey: clientKey)
                return try await transport.sendPowerAction(
                    request.action,
                    requestID: request.requestID,
                    host: host,
                    port: port,
                    hostPublicKey: request.hostPublicKey,
                    timeoutSeconds: request.timeoutSeconds,
                    canSendPowerFrame: request.canSendPowerFrame
                )
            },
            sendDualWSS: { _, route, _ throws(NetworkAdapterError) in
                attempted.withLock { $0.append("wss:\(route.canonicalString)") }
                throw .connectionClosed
            }
        )
        let outcome = await client.sendPowerAction(
            .sleep,
            routes: [lanRoute, tunnelRoute],
            hostPublicKey: hostKey.publicKey,
            hostAllowance: .personal,
            timeoutSeconds: 0.12
        )
        #expect(outcome == .replyUncertain)
        #expect(attempted.withLock { $0 } == ["quic:127.0.0.1"])
        #expect(hostHandlerCalls.withLock { $0 } == 1)

        let wssClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        do {
            _ = try await wssClient.sendPowerAction(
                .sleep,
                endpoint: wssEndpoint,
                hostPublicKey: hostKey.publicKey,
                timeoutSeconds: 0.12
            )
            Issue.record("Expected powerActionReplyUncertain on lost Dual-WSS reply")
        } catch {
            guard case .powerActionReplyUncertain = error else {
                Issue.record("Expected powerActionReplyUncertain, got \(error)")
                return
            }
        }
    }

    @Test("Pre-transmit power frame gate aborts QUIC and Dual-WSS with 0 Host calls")
    func preTransmitGateAbortsBeforeFrameSubmission() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled
        )
        let hostCalls = Mutex(0)
        await arbiter.setPowerActionHandler { request in
            hostCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }

        let wssServer = HostDualWebSocketServer(arbiter: arbiter)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)

        let quicChecks = Mutex(0)
        let quicClient = ClientQuicTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.powerActionCancelledByCaller) {
            _ = try await quicClient.sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostKey.publicKey,
                canSendPowerFrame: {
                    let count = quicChecks.withLock {
                        $0 += 1
                        return $0
                    }
                    return count == 1
                }
            )
        }
        #expect(quicChecks.withLock { $0 } == 2)

        let wssChecks = Mutex(0)
        let wssClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.powerActionCancelledByCaller) {
            _ = try await wssClient.sendPowerAction(
                .sleep,
                endpoint: wssEndpoint,
                hostPublicKey: hostKey.publicKey,
                canSendPowerFrame: {
                    let count = wssChecks.withLock {
                        $0 += 1
                        return $0
                    }
                    return count == 1
                }
            )
        }
        #expect(wssChecks.withLock { $0 } == 2)
        #expect(hostCalls.withLock { $0 } == 0)
    }

    private func makeForbiddenPowerActionFrames() throws -> [WireFrame] {
        try [
            WireFrame(
                channel: .control,
                payload: ControlMessage.hello(HelloPayload(deviceName: "Evil", supportsHEVC: true)).encode()
            ),
            WireFrame(
                channel: .control,
                payload: ControlMessage.listCareApps(requestID: UUID()).encode()
            ),
            WireFrame(
                channel: .input,
                payload: SurfaceInput(
                    surfaceRevision: 1,
                    event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)
                ).encode()
            ),
            WireFrame(
                channel: .control,
                payload: Data(repeating: 0x41, count: HostSessionArbiter.maxPowerActionPlaintextBytes + 32)
            )
        ]
    }

    private func sendRawPowerActionFrame(
        _ frame: WireFrame,
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey,
        port: UInt16
    ) async -> Bool {
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            return false
        }
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
        let lifetime = CompositeSocketLifetime()
        do {
            let channel = try await client.openReadyStreamChannel(
                to: endpoint,
                lifetime: lifetime,
                connectTimeoutSeconds: 2.0
            )
            defer { Task { await channel.close() } }
            var initiator = try await client.makeInitiator(
                pattern: .ik,
                hostPublicKey: hostPublicKey,
                preSharedKey: nil
            )
            let msg1 = try await client.writeInitiatorMessage1(&initiator, payload: Data())
            let header = try HandshakeClientMessage.powerAction(noiseMessage1: msg1).encode()
            try await channel.sendRaw(header)
            let response = try await HandshakeServerResponse.read(from: channel)
            guard case let .accepted(msg2) = response else {
                return false
            }
            var session = try await client.finishInitiatorHandshake(&initiator, message2: msg2)
            let confirm = try await client.encryptHandshakeMessage(
                &session,
                plaintext: HandshakeConfirmation.powerActionClientTag
            )
            try await channel.sendLengthPrefixedCiphertext(confirm)
            let ready = try await HandshakeFinalResponse.read(from: channel)
            try await client.verifyServerReadyResponse(
                ready,
                expectedTag: HandshakeConfirmation.powerActionReadyTag,
                versionPrefix: HandshakeConfirmation.powerActionReadyPrefix,
                session: &session
            )
            let ciphertext = try await client.encryptHandshakeMessage(&session, plaintext: frame.encode())
            try await channel.sendLengthPrefixedCiphertext(ciphertext)
            _ = try await channel.readLengthPrefixedCiphertext()
            return true
        } catch {
            return false
        }
    }
}
