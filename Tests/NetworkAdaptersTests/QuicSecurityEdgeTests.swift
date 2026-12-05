import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
@testable import NetworkAdapters

private actor SASMatchCoordinator {
    private var clientSAS: String?
    private var hostWaiter: CheckedContinuation<String, Never>?

    func deliverClientSAS(_ sas: String) {
        clientSAS = sas
        if let waiter = hostWaiter {
            hostWaiter = nil
            waiter.resume(returning: sas)
        }
    }

    func waitForClientSAS() async -> String {
        if let existing = clientSAS {
            return existing
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if let existing = clientSAS {
                    continuation.resume(returning: existing)
                } else if Task.isCancelled {
                    continuation.resume(returning: "")
                } else {
                    hostWaiter = continuation
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter() }
        }
    }

    private func cancelWaiter() {
        if let waiter = hostWaiter {
            hostWaiter = nil
            waiter.resume(returning: "")
        }
    }
}

@Suite("QUIC Security, Concurrency, and Frame-Boundary Regression Suite", .timeLimit(.minutes(1)))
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
        await server.setFrameHandler { sessionID, action, host in
            if case .acceptMediaFrame(.video) = action {
                receivedCount.withLock { $0 += 1 }
                if let payload = try? ControlMessage.pong(timestampMs: 4096).encode(),
                   let ack = try? WireFrame(channel: .control, payload: payload) {
                    try? await host.sendFrame(ack, forSession: sessionID)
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

    @Test("Pairing attacker with valid ticketID and wrong PSK cannot persist peer")
    func wrongPskWithValidTicketIDSavesZeroPeers() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .qrCode)

        let attackerKey = NoisePrivateKey()
        let wrongPsk = NoisePreSharedKey.generate()
        var attackerHandshake = try HandshakeState(
            pattern: .ikPSK2,
            role: .initiator,
            localStatic: attackerKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue,
            preSharedKey: wrongPsk
        )
        let msg1 = try attackerHandshake.writeMessage(payload: Data("Attacker".utf8))
        let wire = try HandshakeClientMessage.pairing(ticketID: ticket.ticketID, noiseMessage1: msg1).encode()

        let queue = DispatchQueue(label: "test.attacker.psk")
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
        let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
        try await waitUntilConnectionReady(connection, queue: queue)
        let channel = QuicStreamChannel(connection: connection)
        try await channel.sendRaw(wire)
        let response = try await HandshakeServerResponse.read(from: channel)
        if case let .accepted(message2) = response {
            #expect(throws: NoiseError.authenticationFailed) {
                _ = try attackerHandshake.readMessage(message2)
            }
        }
        await channel.close()
        try await Task.sleep(for: .milliseconds(30))

        #expect(try await peerStore.loadPeers().isEmpty)
        #expect(await server.activePeerPublicKey == nil)
        await server.stop()
    }

    @Test("Unconfirmed same-key reconnect does not preempt an active Client session")
    func unconfirmedSameKeyReconnectDoesNotPreemptActiveSession() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        await installPingEcho(on: server)
        let port = try await server.listen(port: 0)

        let activeClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await activeClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)

        var spoofedInitiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let replayedMsg1 = try spoofedInitiator.writeMessage()
        let wire = try HandshakeClientMessage.reconnect(noiseMessage1: replayedMsg1).encode()
        let queue = DispatchQueue(label: "test.replay.ik")
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
        let replayConn = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
        try await waitUntilConnectionReady(replayConn, queue: queue)
        let replayChannel = QuicStreamChannel(connection: replayConn)
        try await replayChannel.sendRaw(wire)
        _ = try await HandshakeServerResponse.read(from: replayChannel)
        try await replayChannel.sendLengthPrefixedCiphertext(Data(repeating: 0xFF, count: 32))
        await replayChannel.close()
        try await Task.sleep(for: .milliseconds(30))

        let pingPayload = try ControlMessage.ping(timestampMs: 9001).encode()
        try await activeClient.sendFrame(WireFrame(channel: .control, payload: pingPayload))
        let pong = try await activeClient.receiveFrame()
        #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: 9001))

        await activeClient.close()
        await server.stop()
    }

    @Test("Manual Pairing exposes matching provisional SAS on Client before Host approval without deadlock")
    func manualPairingDisplaysProvisionalSASBeforeHostApproval() async throws {
        let coordinator = SASMatchCoordinator()
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            manualSASVerifier: { request in
                let observedClientSAS = await coordinator.waitForClientSAS()
                return observedClientSAS == request.shortAuthenticationString
            }
        )
        await installPingEcho(on: server)
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .manualDetails)

        let client = ClientQuicTransport()
        let finalSAS = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "Manual iPhone",
            onProvisionalSAS: { provisionalSAS in
                await coordinator.deliverClientSAS(provisionalSAS)
            }
        )
        #expect(finalSAS.count == 6)
        #expect(await server.activeShortAuthenticationString == finalSAS)
        #expect(try await peerStore.loadPeers().count == 1)

        let pingPayload = try ControlMessage.ping(timestampMs: 707).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: pingPayload))
        let pong = try await client.receiveFrame()
        #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: 707))

        await client.close()
        await server.stop()
    }
}

extension QuicSecurityEdgeTests {
    @Test("Revoking a peer mid-reconnect invalidates the pending attempt and blocks session install")
    func revocationDuringInFlightReconnectPreventsSessionInstall() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)

        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let msg1 = try initiator.writeMessage()
        let wire = try HandshakeClientMessage.reconnect(noiseMessage1: msg1).encode()

        let queue = DispatchQueue(label: "test.revoke.inflight")
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
        let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
        try await waitUntilConnectionReady(connection, queue: queue)
        let channel = QuicStreamChannel(connection: connection)
        try await channel.sendRaw(wire)

        let response = try await HandshakeServerResponse.read(from: channel)
        guard case let .accepted(message2) = response else {
            Issue.record("Expected accepted message 2 before revocation, got \(response)")
            await channel.close()
            await server.stop()
            return
        }
        _ = try initiator.readMessage(message2)
        var session = try initiator.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)

        try await server.revokePeer(publicKey: clientKey.publicKey)

        let confirmCiphertext = try session.encrypt(HandshakeConfirmation.clientTag)
        let finalOutcome: HandshakeFinalResponse? = await withBoundedChannelCheck {
            try? await channel.sendLengthPrefixedCiphertext(confirmCiphertext)
            return try? await HandshakeFinalResponse.read(from: channel)
        }
        if case .ready = finalOutcome {
            Issue.record("Revoked peer must not receive ready ack")
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await server.activePeerPublicKey == nil)

        await channel.close()
        await server.stop()
    }

    @Test("Stopping HostQuicServer invalidates and cancels in-flight handshakes")
    func stopCancelsInFlightHandshakeWithoutInstallingSession() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)

        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let msg1 = try initiator.writeMessage()
        let wire = try HandshakeClientMessage.reconnect(noiseMessage1: msg1).encode()

        let queue = DispatchQueue(label: "test.stop.inflight")
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
        let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
        try await waitUntilConnectionReady(connection, queue: queue)
        let channel = QuicStreamChannel(connection: connection)
        try await channel.sendRaw(wire)

        let response = try await HandshakeServerResponse.read(from: channel)
        guard case let .accepted(message2) = response else {
            Issue.record("Expected accepted message 2 before stop, got \(response)")
            await channel.close()
            await server.stop()
            return
        }
        _ = try initiator.readMessage(message2)
        var session = try initiator.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)

        await server.stop()

        let confirmCiphertext = try session.encrypt(HandshakeConfirmation.clientTag)
        let finalOutcome: HandshakeFinalResponse? = await withBoundedChannelCheck {
            try? await channel.sendLengthPrefixedCiphertext(confirmCiphertext)
            return try? await HandshakeFinalResponse.read(from: channel)
        }
        if case .ready = finalOutcome {
            Issue.record("Stopped server must not emit ready ack")
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await server.activePeerPublicKey == nil)

        await channel.close()
    }

    @Test("Queued receiveFrame from an old session does not consume or cancel a replacement session")
    func queuedReceiveFromOldSessionDoesNotTouchReplacementSession() async throws {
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

        let activeRead = Task {
            try await client.receiveFrame()
        }
        let activeDeadline = ContinuousClock.now + .seconds(2)
        while await !(client.isReceivingFrame), ContinuousClock.now < activeDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await client.isReceivingFrame)

        let queuedRead = Task {
            try await client.receiveFrame()
        }
        let queuedDeadline = ContinuousClock.now + .seconds(2)
        while await client.queuedReceiveWaiterCount < 1, ContinuousClock.now < queuedDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await client.queuedReceiveWaiterCount == 1)
        queuedRead.cancel()

        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        _ = try? await activeRead.value
        let queuedResult = await queuedRead.result
        if case .success = queuedResult {
            Issue.record("Queued read from old session must not return a frame from the replacement session")
        }

        let pingPayload = try ControlMessage.ping(timestampMs: 4242).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: pingPayload))
        let pong = try await client.receiveFrame()
        #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: 4242))

        await client.close()
        await server.stop()
    }

    @Test("Session-scoped sendFrame rejects stale session IDs after same-key preemption")
    func staleSessionIDSendsNeverReachReplacementClient() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        await installPingEcho(on: server)
        let port = try await server.listen(port: 0)

        let firstClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await firstClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let firstSessionID = try #require(await server.activeSessionID)

        let replacementClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await replacementClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let replacementSessionID = try #require(await server.activeSessionID)
        #expect(replacementSessionID != firstSessionID)

        let staleVideo = try WireFrame(channel: .video, payload: Data([0xAA, 0xBB]))
        await #expect(throws: NetworkAdapterError.connectionClosed) {
            try await server.sendFrame(staleVideo, forSession: firstSessionID)
        }

        let pingPayload = try ControlMessage.ping(timestampMs: 9001).encode()
        try await replacementClient.sendFrame(WireFrame(channel: .control, payload: pingPayload))
        let pong = try await replacementClient.receiveFrame()
        #expect(pong.channel == .control)
        #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: 9001))

        await replacementClient.close()
        await firstClient.close()
        await server.stop()
    }

    func installPingEcho(on server: HostQuicServer) async {
        await server.setFrameHandler { sessionID, action, host in
            if case let .acceptControl(.ping(timestampMs)) = action,
               let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        }
    }

    private func withBoundedChannelCheck<T: Sendable>(
        timeout: Duration = .milliseconds(300),
        _ operation: @escaping @Sendable () async -> T?
    ) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask {
                await operation()
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next().flatMap(\.self)
            group.cancelAll()
            return first
        }
    }
}
