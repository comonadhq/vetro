import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

extension ShortNoisePowerActionDoSBoundsTests {
    enum RawPowerHeaderOutcome: Equatable {
        case accepted
        case rejectedBeforeNoise
        case unexpected
    }

    func makeArbiter(
        hostKey: NoisePrivateKey,
        peers: [NoisePublicKey],
        handshakeTimeoutSeconds: TimeInterval
    ) -> HostSessionArbiter {
        let paired = peers.enumerated().map { index, key in
            PairedPeer(id: "peer-\(index)", name: "Peer \(index)", publicKey: key, pairedAtUnixSeconds: 1000)
        }
        return HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: paired),
            handshakeTimeoutSeconds: handshakeTimeoutSeconds,
            controlHeartbeatPolicy: .disabled
        )
    }

    func makeValidPowerActionMessage1(
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey,
        payloadCount: Int,
        over transportKind: PeerTransportKind = .localNetwork
    ) throws -> Data {
        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostPublicKey,
            prologue: transportKind.noisePrologue,
            preSharedKey: nil
        )
        return try initiator.writeMessage(payload: Data(repeating: 0x41, count: payloadCount))
    }

    func assertPowerActionCodecBoundaries(valid257ByteMessage1: Data) throws {
        let boundary256 = Data(repeating: 0x42, count: HandshakeClientMessage.maxPowerActionNoiseMessage1Bytes)
        let encoded256 = try HandshakeClientMessage.powerAction(noiseMessage1: boundary256).encode()
        #expect(try HandshakeClientMessage.decode(encoded256) == .powerAction(noiseMessage1: boundary256))
        #expect(valid257ByteMessage1.count == 257)
        let raw0x04Wire = ShortPowerDoSTestHelpers.makeRawPowerActionWireMessage(noiseMessage1: valid257ByteMessage1)
        #expect(throws: NetworkAdapterError.messageTooLarge(maxBytes: 256, actual: 257)) {
            _ = try HandshakeClientMessage.decode(raw0x04Wire)
        }
        #expect(throws: NetworkAdapterError.messageTooLarge(maxBytes: 256, actual: 257)) {
            _ = try HandshakeClientMessage.powerAction(noiseMessage1: valid257ByteMessage1).encode()
        }
    }

    func assertArbiterRejectsOversizedPowerActionMessage1(
        arbiter: HostSessionArbiter,
        oversizedMessage1: Data
    ) async throws {
        let syntheticListenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: syntheticListenerID)
        let routeContext = PeerRouteContext(
            listenerID: syntheticListenerID,
            acceptedEpoch: 1,
            transportKind: .localNetwork,
            remoteAddress: nil,
            tailscalePeerIdentity: nil,
            tailscaleLocalAPIGeneration: nil,
            requiresQuickTunnelApproval: false
        )
        await #expect(throws: NetworkAdapterError.messageTooLarge(maxBytes: 256, actual: 257)) {
            _ = try await arbiter.authenticateClientMessage(
                .powerAction(noiseMessage1: oversizedMessage1),
                routeContext: routeContext,
                on: UnusedPowerActionWireChannel()
            )
        }
    }

    func launchHeldPowerActions(
        count: Int,
        clientKey: NoisePrivateKey,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) -> [Task<PowerActionResult, any Error>] {
        (0 ..< count).map { _ in
            Task {
                let client = ClientQuicTransport(clientStaticKey: clientKey)
                return try await client.sendPowerAction(
                    .lock,
                    host: "127.0.0.1",
                    port: port,
                    hostPublicKey: hostPublicKey,
                    timeoutSeconds: 10.0
                )
            }
        }
    }

    func assertExcessPowerActionsRejectedBusy(
        quicPort: UInt16,
        wssPort: UInt16,
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey
    ) async throws {
        let excessQuicStart = ContinuousClock.now
        await #expect(throws: NetworkAdapterError.unverifiedHandshakeRejection(.hostBusy)) {
            let excessQuic = ClientQuicTransport(clientStaticKey: clientKey)
            _ = try await excessQuic.sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: 2.0
            )
        }
        #expect(ContinuousClock.now - excessQuicStart < .seconds(1.5))

        let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)
        let excessWSSStart = ContinuousClock.now
        await #expect(throws: NetworkAdapterError.unverifiedHandshakeRejection(.hostBusy)) {
            let excessWSS = ClientDualWebSocketTransport(clientStaticKey: clientKey)
            _ = try await excessWSS.sendPowerAction(
                .lock,
                endpoint: wssEndpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: 2.0
            )
        }
        #expect(ContinuousClock.now - excessWSSStart < .seconds(1.5))
    }

    func assertFollowUpQuicLockSucceeds(
        clientKey: NoisePrivateKey,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws {
        let followUpID = UUID()
        let followUp = try await ClientQuicTransport(clientStaticKey: clientKey).sendPowerAction(
            .lock,
            requestID: followUpID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostPublicKey,
            timeoutSeconds: 5.0
        )
        #expect(followUp == PowerActionResult(requestID: followUpID, action: .lock, status: .done))
    }

    func assertDualWSSUnauthenticatedCap(
        arbiter: HostSessionArbiter,
        hostKey: NoisePrivateKey,
        sessionKey: NoisePrivateKey,
        powerKey: NoisePrivateKey
    ) async throws {
        let trackedLatch = EntryCounterLatch()
        defer { trackedLatch.release() }
        let cap = 4
        let wssServer = HostDualWebSocketServer(
            arbiter: arbiter,
            handshakeTimeoutSeconds: 10.0,
            maxUnauthenticatedConnections: cap
        )
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)

        let sessionClient = ClientDualWebSocketTransport(clientStaticKey: sessionKey)
        _ = try await sessionClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        defer { Task { await sessionClient.close() } }
        _ = try await negotiateTestSession(
            on: arbiter,
            send: sessionClient.sendFrame,
            receive: sessionClient.receiveFrame
        )
        let sessionID = try #require(await arbiter.activeSessionID)
        let drainedActiveSlot = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 2.0) {
            await wssServer.activeUnauthenticatedConnectionCount == 0
        }
        #expect(drainedActiveSlot)

        await wssServer.setStreamTrackedHook { _ in trackedLatch.recordEntryOnly() }
        var stalledSockets: [NWConnection] = []
        defer { stalledSockets.forEach { $0.cancel() } }
        for _ in 0 ..< cap {
            let socket = try await ShortPowerDoSTestHelpers.openRawLoopbackTCP(port: wssPort)
            stalledSockets.append(socket)
        }
        await trackedLatch.waitForEntries(cap)

        let excessClosed = await ShortPowerDoSTestHelpers.probeExcessTCPRejectedImmediately(port: wssPort)
        #expect(excessClosed)
        #expect(trackedLatch.entryCount == cap)
        #expect(await wssServer.rejectedUnauthenticatedConnectionCount >= 1)
        #expect(await arbiter.activeSessionID == sessionID)

        stalledSockets.removeFirst().cancel()
        let slotReleased = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 2.0) {
            await wssServer.activeUnauthenticatedConnectionCount < cap
        }
        #expect(slotReleased)
        let validID = UUID()
        let result = try await ClientDualWebSocketTransport(clientStaticKey: powerKey).sendPowerAction(
            .lock,
            requestID: validID,
            endpoint: endpoint,
            hostPublicKey: hostKey.publicKey,
            timeoutSeconds: 5.0
        )
        #expect(result == PowerActionResult(requestID: validID, action: .lock, status: .done))
    }

    func assertQuicUnauthenticatedCap(
        arbiter: HostSessionArbiter,
        hostKey: NoisePrivateKey,
        sessionKey: NoisePrivateKey,
        powerKey: NoisePrivateKey
    ) async throws {
        try await assertQuicActiveSessionReleasesUnauthenticatedSlot(
            arbiter: arbiter,
            hostKey: hostKey,
            sessionKey: sessionKey
        )
        let cap = 4
        let quicServer = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(handshakeTimeoutSeconds: 10.0, maxUnauthenticatedConnections: cap)
        )
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }

        let sessionClient = ClientQuicTransport(clientStaticKey: sessionKey)
        _ = try await sessionClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        defer { Task { await sessionClient.close() } }
        _ = try await negotiateTestSession(
            on: arbiter,
            send: sessionClient.sendFrame,
            receive: sessionClient.receiveFrame
        )
        let sessionID = try #require(await arbiter.activeSessionID)
        let baselineUnauth = await quicServer.activeUnauthenticatedConnectionCount
        #expect(baselineUnauth <= 1)

        var stalledQuicChannels = try await openStalledQuicChannels(
            count: cap - baselineUnauth,
            port: quicPort,
            clientKey: powerKey
        )
        defer { stalledQuicChannels.forEach { ch in Task { await ch.close() } } }
        let reachedQuicCap = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 2.0) {
            await quicServer.activeUnauthenticatedConnectionCount == cap
        }
        #expect(reachedQuicCap)
        try await assertExcessQuicCancelledBeforeAdmissionReturns(
            quicServer: quicServer,
            quicPort: quicPort,
            powerKey: powerKey,
            hostPublicKey: hostKey.publicKey,
            cap: cap
        )
        #expect(await arbiter.activeSessionID == sessionID)
        let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 91).encode())
        try await sessionClient.sendFrame(ping)

        for _ in 0 ..< 2 {
            await stalledQuicChannels.removeFirst().close()
        }
        let releasedQuicSlots = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 2.0) {
            await quicServer.activeUnauthenticatedConnectionCount <= cap - 2
        }
        #expect(releasedQuicSlots)
        try await assertFollowUpQuicLockSucceeds(
            clientKey: powerKey,
            port: quicPort,
            hostPublicKey: hostKey.publicKey
        )
    }

    private func assertExcessQuicCancelledBeforeAdmissionReturns(
        quicServer: HostQuicServer,
        quicPort: UInt16,
        powerKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey,
        cap: Int
    ) async throws {
        let arbiter = await quicServer.arbiter
        let startedBeforeExcess = await quicServer.startedIncomingConnectionCount
        let noiseBeforeExcess = await arbiter.noiseHandshakeAttemptCount
        let rejectedConnection = Mutex<NWConnection?>(nil)
        await quicServer.setExcessConnectionRejectedHookForTesting { connection in
            rejectedConnection.withLock { existing in
                if existing == nil {
                    existing = connection
                }
            }
        }
        defer { Task { await quicServer.setExcessConnectionRejectedHookForTesting(nil) } }
        let excessStart = ContinuousClock.now
        let excessClientTask = Task {
            let client = ClientQuicTransport(clientStaticKey: powerKey)
            return try await client.sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: 5.0
            )
        }
        defer { excessClientTask.cancel() }
        let rejectedInTime = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 1.5) {
            rejectedConnection.withLock { $0 != nil }
        }
        #expect(rejectedInTime)
        #expect(ContinuousClock.now - excessStart < .seconds(1.5))
        let cancelledConnection = try #require(rejectedConnection.withLock { $0 })
        let cancelledBeforeReturn = await ShortPowerDoSTestHelpers.verifyRejectedConnectionWasCancelledUnstarted(
            cancelledConnection
        )
        #expect(cancelledBeforeReturn)
        await quicServer.setExcessConnectionRejectedHookForTesting(nil)
        excessClientTask.cancel()
        _ = await excessClientTask.result
        #expect(await quicServer.activeUnauthenticatedConnectionCount == cap)
        #expect(await quicServer.rejectedUnauthenticatedConnectionCount >= 1)
        #expect(await quicServer.startedIncomingConnectionCount == startedBeforeExcess)
        #expect(await arbiter.noiseHandshakeAttemptCount == noiseBeforeExcess)
    }

    private func openStalledQuicChannels(
        count: Int,
        port: UInt16,
        clientKey: NoisePrivateKey
    ) async throws -> [QuicStreamChannel] {
        let helper = ClientQuicTransport(clientStaticKey: clientKey)
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let endpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        var channels: [QuicStreamChannel] = []
        for _ in 0 ..< count {
            let channel = try await helper.openReadyStreamChannel(
                to: endpoint,
                lifetime: CompositeSocketLifetime(),
                connectTimeoutSeconds: 2.0
            )
            channels.append(channel)
        }
        return channels
    }

    private func assertQuicActiveSessionReleasesUnauthenticatedSlot(
        arbiter: HostSessionArbiter,
        hostKey: NoisePrivateKey,
        sessionKey: NoisePrivateKey
    ) async throws {
        let server = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(handshakeTimeoutSeconds: 0.25)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        let client = ClientQuicTransport(clientStaticKey: sessionKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }
        _ = try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        let drained = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 2.0) {
            await server.activeUnauthenticatedConnectionCount == 0
        }
        #expect(drained)
        let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 88).encode())
        try await client.sendFrame(ping)
        await client.close()
        await server.stop()
    }
}
