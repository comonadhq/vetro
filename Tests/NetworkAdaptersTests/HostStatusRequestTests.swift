import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

private struct StatusHost {
    let hostKey = NoisePrivateKey()
    let phoneKey = NoisePrivateKey()
    let arbiter: HostSessionArbiter
    let quicServer: HostQuicServer
    let webServer: HostDualWebSocketServer
    let reads = Reads()
    let powerCalls = Reads()

    final class Reads: Sendable {
        private let count = Mutex(0)

        var value: Int {
            count.withLock { $0 }
        }

        func add() {
            count.withLock { $0 += 1 }
        }
    }

    init(reading: HostResourceSnapshot?) async {
        arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: phoneKey.publicKey, pairedAtUnixSeconds: 1000)
            ]),
            controlHeartbeatPolicy: .disabled
        )
        quicServer = HostQuicServer(arbiter: arbiter)
        webServer = HostDualWebSocketServer(arbiter: arbiter)
        await arbiter.setStatusHandler { [reads] in
            reads.add()
            return reading
        }
        await arbiter.setPowerActionHandler { [powerCalls] request in
            powerCalls.add()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
    }

    func stop() async {
        await quicServer.stop()
        await webServer.stop()
    }

    static func reading(diskAvailable: UInt64 = 212) throws -> HostResourceSnapshot {
        try HostResourceSnapshot(
            cpuUsagePermille: 120,
            memoryUsedBytes: 18,
            memoryAvailableBytes: 6,
            memoryTotalBytes: 24,
            diskAvailableBytes: diskAvailable,
            diskTotalBytes: 1000,
            uptimeSeconds: 7,
            battery: nil
        )
    }
}

private struct OpenShortRequest {
    let phone: ClientQuicTransport
    let channel: QuicStreamChannel
    let firstMessage: Data
    var initiator: HandshakeState
}

@Suite("Host Status Request", .loopbackNetwork, .timeLimit(.minutes(1)))
struct HostStatusRequestTests {
    @Test("Both transports give one reading, and an open Session goes on [control:status-answer]")
    func bothTransportsAnswer() async throws {
        let reading = try StatusHost.reading()
        let host = await StatusHost(reading: reading)
        let port = try await host.quicServer.listen(port: 0)
        let webPort = try await host.webServer.listen(port: 0)
        let session = ClientQuicTransport(clientStaticKey: host.phoneKey)
        _ = try await session.connect(host: "127.0.0.1", port: port, hostPublicKey: host.hostKey.publicKey)
        _ = try await negotiateTestSession(on: host.arbiter, send: session.sendFrame, receive: session.receiveFrame)
        let sessionID = try #require(await host.arbiter.activeSessionID)

        let quic = try await ClientQuicTransport(clientStaticKey: host.phoneKey).askStatus(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: host.hostKey.publicKey,
            timeoutSeconds: 5
        )
        let web = ClientDualWebSocketTransport(clientStaticKey: host.phoneKey)
        let socket = try await web.askStatus(
            endpoint: DualWebSocketEndpoint(loopbackPort: webPort),
            hostPublicKey: host.hostKey.publicKey,
            timeoutSeconds: 5
        )
        for answer in [quic, socket] {
            guard case .reading(_, reading) = answer else {
                Issue.record("Expected the reading, got \(answer)")
                continue
            }
        }
        #expect(await web.openedMediaSocketCountForTesting == 0)
        #expect(host.reads.value == 2)
        #expect(host.powerCalls.value == 0)
        #expect(await host.arbiter.activeSessionID == sessionID)
        await session.close()
        await host.stop()
    }

    @Test("A stranger and a removed phone get no reading, and the Mac reads nothing [control:status-only-paired]")
    func onlyPairedPhones() async throws {
        let host = try await StatusHost(reading: StatusHost.reading())
        let port = try await host.quicServer.listen(port: 0)
        let stranger = client(NoisePrivateKey())
        #expect(await status(from: stranger, host, port: port) == .removedFromHost)
        try await host.arbiter.revokePeer(publicKey: host.phoneKey.publicKey)
        #expect(await status(from: client(host.phoneKey), host, port: port) == .removedFromHost)
        #expect(host.reads.value == 0)
        await host.stop()
    }

    @Test("Connections of a removed phone that say nothing hold no place [control:status-stalled]")
    func stalledStrangersHoldNoPlace() async throws {
        let reading = try StatusHost.reading()
        let host = await StatusHost(reading: reading)
        let port = try await host.quicServer.listen(port: 0)
        let stranger = NoisePrivateKey()
        var open: [QuicStreamChannel] = []
        for _ in 0 ..< HostSessionArbiter.maxConcurrentStatusRequests {
            try await open.append(openShortRequest(.status, key: stranger, to: host, port: port).channel)
        }
        let answer = await status(from: client(host.phoneKey), host, port: port)
        #expect(answer == .reading(reading))
        for channel in open {
            await channel.close()
        }
        await host.stop()
    }

    @Test(
        "A copied first message of a paired phone takes no place [control:short-replay-no-place]",
        arguments: [ShortRequestMode.status, .power]
    )
    func copiedFirstMessageTakesNoPlace(mode: ShortRequestMode) async throws {
        let reading = try StatusHost.reading()
        let host = await StatusHost(reading: reading)
        let port = try await host.quicServer.listen(port: 0)
        let first = try await openShortRequest(mode, key: host.phoneKey, to: host, port: port)
        var open = [first.channel]
        let places = mode == .status
            ? HostSessionArbiter.maxConcurrentStatusRequests
            : HostSessionArbiter.defaultMaxConcurrentPowerActions
        for _ in 0 ..< places {
            try await open.append(openChannel(from: first.phone, port: port, firstMessage: first.firstMessage))
        }
        for channel in open {
            guard case .accepted = try await HandshakeServerResponse.read(from: channel) else {
                Issue.record("The Mac refused a first message of a paired phone")
                continue
            }
        }

        switch mode {
        case .status:
            #expect(await status(from: client(host.phoneKey), host, port: port) == .reading(reading))
        case .power:
            let answer = try await ClientQuicTransport(clientStaticKey: host.phoneKey).sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: port,
                hostPublicKey: host.hostKey.publicKey
            )
            #expect(answer.status == .done)
        case .words:
            Issue.record("A word line is not a request")
        }
        #expect(host.reads.value + host.powerCalls.value == 1)
        for channel in open {
            await channel.close()
        }
        await host.stop()
    }

    @Test("A phone that the Mac removes during the reading gets no numbers [control:status-removed-late]")
    func removalDuringTheReading() async throws {
        let reading = try StatusHost.reading()
        let host = await StatusHost(reading: reading)
        let port = try await host.quicServer.listen(port: 0)
        let key = host.phoneKey.publicKey
        await host.arbiter.setStatusHandler { [arbiter = host.arbiter, reads = host.reads] in
            try? await arbiter.revokePeer(publicKey: key)
            reads.add()
            return reading
        }
        #expect(await status(from: client(host.phoneKey), host, port: port) == .noAnswer)
        #expect(host.reads.value == 1)
        await host.stop()
    }

    @Test("The Mac reads for four requests at a time, and each end gives a place back [control:status-places]")
    func fourPlaces() async throws {
        let reading = try StatusHost.reading()
        let host = await StatusHost(reading: reading)
        let port = try await host.quicServer.listen(port: 0)
        let isOpen = Mutex(false)
        await host.arbiter.setStatusHandler { [reads = host.reads] in
            reads.add()
            while !isOpen.withLock(\.self), !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
            }
            return reading
        }
        let places = HostSessionArbiter.maxConcurrentStatusRequests
        try await withThrowingTaskGroup(of: HostStatusAnswer.self) { group in
            for _ in 0 ..< places {
                group.addTask { await status(from: client(host.phoneKey), host, port: port, timeoutSeconds: 40) }
            }
            #expect(await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 20) { host.reads.value == places })
            await #expect(throws: NetworkAdapterError.hostBusy) {
                try await ClientQuicTransport(clientStaticKey: host.phoneKey).askStatus(
                    host: "127.0.0.1",
                    port: port,
                    hostPublicKey: host.hostKey.publicKey,
                    timeoutSeconds: 10
                )
            }
            isOpen.withLock { $0 = true }
            for try await answer in group {
                #expect(answer == .reading(reading))
            }
        }
        #expect(await status(from: client(host.phoneKey), host, port: port) == .reading(reading))
        #expect(host.reads.value == places + 1)
        await host.stop()
    }

    @Test("Each short connection takes only its own message [control:status-one-message]")
    func eachModeTakesItsOwnMessage() async throws {
        let host = try await StatusHost(reading: StatusHost.reading())
        let port = try await host.quicServer.listen(port: 0)
        let messages: [(ShortRequestMode, ControlMessage)] = [
            (.status, .lockMac(requestID: UUID())),
            (.status, .hostStatus(.notReady(requestID: UUID()))),
            (.power, .hostStatus(.ask(requestID: UUID())))
        ]
        for (mode, message) in messages {
            await #expect(throws: NetworkAdapterError.self) {
                try await sendRaw(message, mode: mode, to: host, port: port)
            }
        }
        #expect(host.reads.value == 0)
        #expect(host.powerCalls.value == 0)
        await host.stop()
    }

    @Test("A Mac with no reading says so, and the phone shows no answer")
    func notReady() async {
        let host = await StatusHost(reading: nil)
        let port = try? await host.quicServer.listen(port: 0)
        #expect(await status(from: client(host.phoneKey), host, port: port ?? 0) == .noAnswer)
        #expect(host.reads.value == 1)
        await host.stop()
    }

    @Test("The status request goes one time, to the address that answers first [control:status-first-route]")
    func requestGoesToTheFirstAnswer() async throws {
        let reading = try StatusHost.reading()
        let asked = FallbackAttemptRecorder()
        let client = HostStatusClient(dialer: dialer(question: { host, _, _, _ throws(NetworkAdapterError) in
            guard host != "192.0.2.1" else {
                try? await Task.sleep(for: .seconds(30))
                throw .requestTimedOut
            }
            guard host != "192.0.2.2" else {
                throw .noise(.authenticationFailed)
            }
            return 1
        }, send: { _, host, _ throws(NetworkAdapterError) in
            asked.recordAttempt(host)
            return .reading(requestID: UUID(), reading)
        }))
        let start = ContinuousClock.now
        let answer = await client.readStatus(
            routes: ["192.0.2.1", "192.0.2.2", "192.0.2.3", "192.0.2.4"].map { .localNetwork(host: $0, port: 1) },
            hostPublicKey: NoisePrivateKey().publicKey,
            timeoutSeconds: 5
        )
        #expect(answer == .reading(reading))
        #expect(asked.attempted == ["192.0.2.3"])
        #expect(ContinuousClock.now - start < .seconds(4))
    }

    @Test("A found device that does not prove the key of the Mac gets no request [control:status-nearby-stranger]")
    func foundStrangerGetsNoRequest() async throws {
        let reading = try StatusHost.reading()
        let asked = FallbackAttemptRecorder()
        var savedMac = dialer(question: { _, _, _, _ throws(NetworkAdapterError) in
            throw .connectionClosed
        }, send: { _, host, _ throws(NetworkAdapterError) in
            asked.recordAttempt(host)
            return .reading(requestID: UUID(), reading)
        })
        let key = NoisePrivateKey().publicKey
        savedMac.nearbyMacs = NearbyMacs(updates: {
            AsyncStream { search in
                search.yield([DiscoveredLocalHost(
                    serviceName: "Studio Mac",
                    domain: "local.",
                    hostPublicKeyFingerprint: String(key.hexString.prefix(16)),
                    port: 1,
                    endpoint: .hostPort(host: "192.0.2.9", port: 1)
                )])
                search.finish()
            }
        }, ask: { _, _ throws(NetworkAdapterError) in
            throw .noise(.authenticationFailed)
        }, send: { _, mac throws(NetworkAdapterError) in
            asked.recordAttempt(mac.serviceName)
            return .reading(requestID: UUID(), reading)
        })
        let answer = await HostStatusClient(dialer: savedMac).readStatus(
            routes: [.localNetwork(host: "192.0.2.1", port: 1)],
            hostPublicKey: key,
            timeoutSeconds: 5
        )
        #expect(answer == .noAnswer)
        #expect(asked.attempted.isEmpty)
    }

    @Test("All routes together end at one time limit [control:status-time-limit]")
    func oneTimeLimit() async {
        let client = HostStatusClient(dialer: dialer(question: { _, _, _, _ throws(NetworkAdapterError) in
            try? await Task.sleep(for: .seconds(30))
            throw .requestTimedOut
        }, send: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }))
        let start = ContinuousClock.now
        let answer = await client.readStatus(
            routes: [.localNetwork(host: "127.0.0.1", port: 1), .localNetwork(host: "127.0.0.2", port: 1)],
            hostPublicKey: NoisePrivateKey().publicKey,
            timeoutSeconds: 0.2
        )
        #expect(answer == .noAnswer)
        #expect(ContinuousClock.now - start < .seconds(20))
    }

    @Test("Only a proven refusal deletes a reading, and it ends the search", arguments: [
        (NetworkAdapterError.unauthorizedPeer, HostStatusAnswer.removedFromHost, 1),
        (.hostDoesNotSupportQuickPower, .hostTooOld, 1),
        (.protocolViolation(.unsupportedProtocolVersion(12)), .otherVersion(12), 1),
        (.peerPersistenceFailed("devices"), .noAnswer, 1),
        (.unverifiedHandshakeRejection(.unauthorizedPeer), .noAnswer, 2),
        (.noise(.authenticationFailed), .noAnswer, 2),
        (.hostBusy, .noAnswer, 2),
        (.connectionClosed, .noAnswer, 2)
    ])
    func refusals(error: NetworkAdapterError, answer: HostStatusAnswer, requests: Int) async {
        let asked = FallbackAttemptRecorder()
        let client = HostStatusClient(dialer: dialer { _, host, _ throws(NetworkAdapterError) in
            asked.recordAttempt(host)
            throw error
        })
        #expect(await client.readStatus(
            routes: [.localNetwork(host: "127.0.0.1", port: 1), .localNetwork(host: "127.0.0.2", port: 1)],
            hostPublicKey: NoisePrivateKey().publicKey,
            timeoutSeconds: 2
        ) == answer)
        #expect(asked.attempted.count == requests)
    }
}

private extension HostStatusRequestTests {
    func sendRaw(
        _ message: ControlMessage,
        mode: ShortRequestMode,
        to host: StatusHost,
        port: UInt16
    ) async throws(NetworkAdapterError) {
        var open = try await openShortRequest(mode, key: host.phoneKey, to: host, port: port)
        let phone = open.phone
        let channel = open.channel
        guard case let .accepted(message2) = try await HandshakeServerResponse.read(from: channel) else {
            throw .invalidHandshakeHeader
        }
        var session = try await phone.finishInitiatorHandshake(&open.initiator, message2: message2)
        let confirmation = try await phone.encryptHandshakeMessage(&session, plaintext: mode.clientTag)
        try await channel.sendLengthPrefixedCiphertext(confirmation)
        try await phone.verifyServerReadyResponse(
            HandshakeFinalResponse.read(from: channel),
            expectedTag: mode.readyTag,
            versionPrefix: mode.readyPrefix,
            session: &session
        )
        let request = try await phone.encryptHandshakeMessage(&session, plaintext: message.controlFrameBytes())
        try await channel.sendLengthPrefixedCiphertext(request)
        _ = try await channel.readLengthPrefixedCiphertext(maxCiphertextBytes: 4096)
    }

    func openShortRequest(
        _ mode: ShortRequestMode,
        key: NoisePrivateKey,
        to host: StatusHost,
        port: UInt16
    ) async throws(NetworkAdapterError) -> OpenShortRequest {
        let phone = ClientQuicTransport(clientStaticKey: key)
        var initiator = try await phone.makeInitiator(
            pattern: .ik,
            hostPublicKey: host.hostKey.publicKey,
            preSharedKey: nil
        )
        let message1 = try await phone.writeInitiatorMessage1(&initiator, payload: mode.wireMode.sealedKind)
        let firstMessage = try mode.wireHeader(noiseMessage1: message1).encode()
        let channel = try await openChannel(from: phone, port: port, firstMessage: firstMessage)
        return OpenShortRequest(phone: phone, channel: channel, firstMessage: firstMessage, initiator: initiator)
    }

    func openChannel(
        from phone: ClientQuicTransport,
        port: UInt16,
        firstMessage: Data
    ) async throws(NetworkAdapterError) -> QuicStreamChannel {
        let channel = try await phone.openReadyStreamChannel(
            to: phone.quicEndpoint(host: "127.0.0.1", port: port),
            lifetime: CompositeSocketLifetime(),
            connectTimeoutSeconds: 2
        )
        try await channel.sendRaw(firstMessage)
        return channel
    }

    func dialer(
        question: ConnectionCheckEngine.QUICRouteProber? = nil,
        send: @escaping ShortRequestDialer<HostStatusMessage>.QUICSender
    ) -> ShortRequestDialer<HostStatusMessage> {
        ShortRequestDialer(
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in nil },
            cloudflareAuthProvider: { _ in .none },
            addressCheck: question.map { ConnectionCheckEngine(hostAddressResolver: { [$0] }, probeQUIC: $0) },
            sendQUIC: send,
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
    }

    func client(_ key: NoisePrivateKey) -> HostStatusClient {
        HostStatusClient(
            clientStaticKey: key,
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in nil },
            cloudflareAuthProvider: { _ in .none }
        )
    }

    func status(
        from client: HostStatusClient,
        _ host: StatusHost,
        port: UInt16,
        timeoutSeconds: Double = 4
    ) async -> HostStatusAnswer {
        await client.readStatus(
            routes: [.localNetwork(host: "127.0.0.1", port: port)],
            hostPublicKey: host.hostKey.publicKey,
            timeoutSeconds: timeoutSeconds
        )
    }
}
