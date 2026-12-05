import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
@testable import NetworkAdapters

private final class MutableClock: Sendable {
    private let current: Mutex<Int64>

    init(initial: Int64) {
        current = Mutex(initial)
    }

    func now() -> Int64 {
        current.withLock { $0 }
    }

    func advance(by seconds: Int64) {
        current.withLock { $0 += seconds }
    }
}

private actor ActionRecorder {
    private var actions: [SessionAction] = []
    private var rejectedInputs: [ProtocolError] = []

    func record(_ action: SessionAction) {
        actions.append(action)
    }

    func recordRejectedInput(_ error: ProtocolError) {
        rejectedInputs.append(error)
    }

    func allActions() -> [SessionAction] {
        actions
    }

    func allRejectedInputs() -> [ProtocolError] {
        rejectedInputs
    }
}

@Suite("Loopback QUIC Transport, Noise Authentication, Contention, and Revocation", .timeLimit(.minutes(1)))
struct QuicTransportTests {
    @Test(
        "Pairing and reconnect round-trip encrypted WireFrames with matching SAS [control:quic-loopback-roundtrip]"
    )
    func pairingAndPinnedReconnectRoundTrip() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        await installEchoHandler(on: server)
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .qrCode)

        let clientKey = NoisePrivateKey()
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let pairSAS = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        let serverPairSAS = await server.activeShortAuthenticationString
        #expect(pairSAS.count == 6)
        #expect(serverPairSAS == pairSAS)

        let pingPayload = try ControlMessage.ping(timestampMs: 42000).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: pingPayload))
        let pongFrame = try await client.receiveFrame()
        #expect(pongFrame.channel == .control)
        #expect(try ControlMessage.decode(pongFrame.payload) == .pong(timestampMs: 42000))

        let savedPeers = try await peerStore.loadPeers()
        #expect(savedPeers.count == 1)
        #expect(savedPeers.first?.name == "Alex iPhone")
        await client.close()

        let reconnectClient = ClientQuicTransport(clientStaticKey: clientKey)
        let reconnectSAS = try await reconnectClient.connect(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(await server.activeShortAuthenticationString == reconnectSAS)

        let ping2Payload = try ControlMessage.ping(timestampMs: 99001).encode()
        try await reconnectClient.sendFrame(WireFrame(channel: .control, payload: ping2Payload))
        let pong2Frame = try await reconnectClient.receiveFrame()
        #expect(try ControlMessage.decode(pong2Frame.payload) == .pong(timestampMs: 99001))

        await reconnectClient.close()
        await server.stop()
    }

    @Test("Unknown key, expired PSK, and replayed PSK fail authentication [control:quic-auth-rejections]")
    func unknownKeyExpiredAndReplayedPskRejected() async throws {
        let clock = MutableClock(initial: 10000)
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            clock: { clock.now() }
        )
        let port = try await server.listen(port: 0)

        let stranger = ClientQuicTransport()
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await stranger.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }

        let expiringTicket = await server.beginPairing(mode: .qrCode, ttlSeconds: 60)
        clock.advance(by: 60)
        let lateClient = ClientQuicTransport()
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await lateClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: expiringTicket.preSharedKey
            )
        }

        let singleUseTicket = await server.beginPairing(mode: .qrCode, ttlSeconds: 120)
        let firstClient = ClientQuicTransport()
        _ = try await firstClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: singleUseTicket.preSharedKey
        )
        await firstClient.close()

        let replayClient = ClientQuicTransport()
        await #expect(throws: NetworkAdapterError.pairingTokenReplayed) {
            _ = try await replayClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: singleUseTicket.preSharedKey
            )
        }

        let peers = try await peerStore.loadPeers()
        #expect(peers.count == 1)
        await server.stop()
    }

    @Test("Manual Pairing enforces SAS verification for both decline and approve")
    func manualPairingEnforcesSASVerification() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let shouldApprove = Mutex(false)
        let observedSAS = Mutex<String?>(nil)
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            manualSASVerifier: { request in
                observedSAS.withLock { $0 = request.shortAuthenticationString }
                return shouldApprove.withLock { $0 }
            }
        )
        let port = try await server.listen(port: 0)
        let declinedTicket = await server.beginPairing(mode: .manualDetails)

        let declinedClient = ClientQuicTransport()
        await #expect(throws: NetworkAdapterError.manualVerificationDenied) {
            _ = try await declinedClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: declinedTicket.preSharedKey
            )
        }
        #expect(observedSAS.withLock { $0 }?.count == 6)
        #expect(try await peerStore.loadPeers().isEmpty)

        shouldApprove.withLock { $0 = true }
        let approvedTicket = await server.beginPairing(mode: .manualDetails)
        let approvedClient = ClientQuicTransport()
        let clientSAS = try await approvedClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: approvedTicket.preSharedKey,
            clientName: "Manual iPad"
        )
        #expect(observedSAS.withLock { $0 } == clientSAS)
        let savedPeers = try await peerStore.loadPeers()
        #expect(savedPeers.count == 1)
        #expect(savedPeers.first?.name == "Manual iPad")

        await approvedClient.close()
        await server.stop()
    }

    @Test("Keychain write failure aborts Pairing with zero saved peers [control:quic-keychain-rollback]")
    func peerStoreFailureRollsBackPairing() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        await peerStore.setInjectedSaveError(.peerPersistenceFailed("keychain locked"))
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .qrCode)

        let client = ClientQuicTransport()
        await #expect(throws: NetworkAdapterError.peerPersistenceFailed("remote host failed to persist pairing")) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey
            )
        }
        #expect(try await peerStore.loadPeers().isEmpty)
        #expect(await server.activePeerPublicKey == nil)
        await server.stop()
    }

    @Test("Mid-session peer revocation terminates active Session and blocks reconnect [control:quic-revocation]")
    func midSessionRevocationClosesSession() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        await installEchoHandler(on: server)
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .qrCode)

        let clientKey = NoisePrivateKey()
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey
        )

        try await server.revokePeer(publicKey: clientKey.publicKey, reason: "owner revoked device")
        #expect(await server.activePeerPublicKey == nil)
        #expect(try await peerStore.loadPeers().isEmpty)

        var sawRevokeOrClose = false
        do {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               try ControlMessage.decode(frame.payload) == .revokeSession(reason: "owner revoked device") {
                sawRevokeOrClose = true
            }
        } catch {
            sawRevokeOrClose = true
        }
        #expect(sawRevokeOrClose)
        await client.close()

        let blockedReconnect = ClientQuicTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await blockedReconnect.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }
        await server.stop()
    }
}

extension QuicTransportTests {
    @Test("Second distinct Client receives hostBusy while same-key reconnect preempts [control:quic-contention]")
    func secondClientBusyAndSameKeyPreempts() async throws {
        let hostKey = NoisePrivateKey()
        let clientOneKey = NoisePrivateKey()
        let clientTwoKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientOneKey.publicKey, pairedAtUnixSeconds: 100),
            PairedPeer(id: "c2", name: "iPad", publicKey: clientTwoKey.publicKey, pairedAtUnixSeconds: 101)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        await installEchoHandler(on: server)
        let port = try await server.listen(port: 0)

        let clientOne = ClientQuicTransport(clientStaticKey: clientOneKey)
        _ = try await clientOne.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)

        let clientTwo = ClientQuicTransport(clientStaticKey: clientTwoKey)
        await #expect(throws: NetworkAdapterError.hostBusy) {
            _ = try await clientTwo.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }

        let ping1 = try ControlMessage.ping(timestampMs: 111).encode()
        try await clientOne.sendFrame(WireFrame(channel: .control, payload: ping1))
        let pong1 = try await clientOne.receiveFrame()
        #expect(try ControlMessage.decode(pong1.payload) == .pong(timestampMs: 111))

        let clientOneReconnect = ClientQuicTransport(clientStaticKey: clientOneKey)
        _ = try await clientOneReconnect.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)

        let ping2 = try ControlMessage.ping(timestampMs: 222).encode()
        try await clientOneReconnect.sendFrame(WireFrame(channel: .control, payload: ping2))
        let pong2 = try await clientOneReconnect.receiveFrame()
        #expect(try ControlMessage.decode(pong2.payload) == .pong(timestampMs: 222))

        await clientOne.close()
        await clientOneReconnect.close()
        await server.stop()
    }

    @Test("Concurrent distinct Clients racing handshake allow exactly one winner and reject the other with hostBusy")
    func concurrentDistinctClientsRaceDeterministically() async throws {
        let hostKey = NoisePrivateKey()
        let clientOneKey = NoisePrivateKey()
        let clientTwoKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientOneKey.publicKey, pairedAtUnixSeconds: 100),
            PairedPeer(id: "c2", name: "iPad", publicKey: clientTwoKey.publicKey, pairedAtUnixSeconds: 101)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        await installEchoHandler(on: server)
        let port = try await server.listen(port: 0)

        let clientOne = ClientQuicTransport(clientStaticKey: clientOneKey)
        let clientTwo = ClientQuicTransport(clientStaticKey: clientTwoKey)

        async let outcomeOne: Result<String, NetworkAdapterError> = {
            do throws(NetworkAdapterError) {
                return try await .success(clientOne.connect(
                    host: "127.0.0.1",
                    port: port,
                    hostPublicKey: hostKey.publicKey
                ))
            } catch {
                return .failure(error)
            }
        }()
        async let outcomeTwo: Result<String, NetworkAdapterError> = {
            do throws(NetworkAdapterError) {
                return try await .success(clientTwo.connect(
                    host: "127.0.0.1",
                    port: port,
                    hostPublicKey: hostKey.publicKey
                ))
            } catch {
                return .failure(error)
            }
        }()

        let (resultOne, resultTwo) = await (outcomeOne, outcomeTwo)
        let winner: ClientQuicTransport
        switch (resultOne, resultTwo) {
        case (.success, .failure(.hostBusy)):
            winner = clientOne
        case (.failure(.hostBusy), .success):
            winner = clientTwo
        default:
            Issue.record("Expected one success and one hostBusy, got \(resultOne) and \(resultTwo)")
            await clientOne.close()
            await clientTwo.close()
            await server.stop()
            return
        }

        let pingPayload = try ControlMessage.ping(timestampMs: 555).encode()
        try await winner.sendFrame(WireFrame(channel: .control, payload: pingPayload))
        let pong = try await winner.receiveFrame()
        #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: 555))

        await clientOne.close()
        await clientTwo.close()
        await server.stop()
    }

    @Test("A probe dials beside an active Session when the Host listens on a port that an earlier Client used")
    func probeBesideSessionOnFormerClientPort() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let earlierHost = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let earlierPort = try await earlierHost.listen(port: 0)
        let formerClientPort = try await dialAndReleaseLocalPort(towardLoopbackPort: earlierPort)
        await earlierHost.stop()

        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: formerClientPort)
        let session = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await session.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let activeSessionID = try #require(await server.activeSessionID)

        let probe = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await probe.probe(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        #expect(await server.activeSessionID == activeSessionID)

        await probe.close()
        await session.close()
        await server.stop()
    }

    private func dialAndReleaseLocalPort(towardLoopbackPort port: UInt16) async throws -> UInt16 {
        let queue = DispatchQueue(label: "test.quic.former-client-port")
        let endpoint = try NWEndpoint.hostPort(host: "127.0.0.1", port: #require(NWEndpoint.Port(rawValue: port)))
        let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
        try await waitUntilConnectionReady(connection, queue: queue)
        guard case let .hostPort(_, localPort) = try #require(connection.currentPath?.localEndpoint) else {
            throw NetworkAdapterError.connectionFailed("the Client flow has no local port")
        }
        await withCheckedContinuation { (cancelled: CheckedContinuation<Void, Never>) in
            connection.stateUpdateHandler = { state in
                if case .cancelled = state {
                    cancelled.resume()
                }
            }
            connection.forceCancel()
        }
        return localPort.rawValue
    }

    @Test("View-only Host blocks input frames while keeping control alive [control:quic-view-only-guard]")
    func viewOnlyHostRejectsInputFrames() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(defaultInputEnabled: false)
        )
        let recorder = ActionRecorder()
        await server.setFrameHandler { sessionID, action, host in
            await recorder.record(action)
            if case let .acceptControl(.ping(timestampMs)) = action,
               let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        }
        await server.setRejectedInputHandler { error in
            await recorder.recordRejectedInput(error)
        }

        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)

        let escalatePayload = try ControlMessage.setInputEnabled(true).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: escalatePayload))

        let clickPayload = try SurfaceInput(
            surfaceRevision: 1,
            event: .pointerButton(
                button: .left,
                isDown: true,
                normalizedX: 0.5,
                normalizedY: 0.5
            )
        ).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: clickPayload))

        let pingPayload = try ControlMessage.ping(timestampMs: 777).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: pingPayload))
        let pongFrame = try await client.receiveFrame()
        #expect(try ControlMessage.decode(pongFrame.payload) == .pong(timestampMs: 777))

        let recordedActions = await recorder.allActions()
        let rejectedInputs = await recorder.allRejectedInputs()
        #expect(rejectedInputs == [.inputDisabledByHost, .inputDisabledByHost])
        #expect(recordedActions.contains { action in
            if case .acceptInput = action {
                return true
            }
            if case .acceptControl(.setInputEnabled) = action {
                return true
            }
            return false
        } == false)

        await client.close()
        await server.stop()
    }

    private func installEchoHandler(on server: HostQuicServer) async {
        await server.setFrameHandler { sessionID, action, host in
            if case let .acceptControl(.ping(timestampMs)) = action,
               let payload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        }
    }
}
