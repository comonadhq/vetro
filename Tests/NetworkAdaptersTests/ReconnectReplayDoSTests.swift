import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

private final class PeerDisconnectLatch: Sendable {
    private struct State {
        var disconnectedKeys: Set<NoisePublicKey> = []
        var waiters: [UUID: (key: NoisePublicKey, continuation: CheckedContinuation<Bool, Never>)] = [:]
        var endedWaiterIDs: Set<UUID> = []
    }

    private enum Registration {
        case alreadyDisconnected
        case ended
        case waiting
    }

    private let state = Mutex(State())

    func recordDisconnect(of peerKey: NoisePublicKey) {
        let matched = state.withLock { box -> [CheckedContinuation<Bool, Never>] in
            box.disconnectedKeys.insert(peerKey)
            let ids = box.waiters.compactMap { $0.value.key == peerKey ? $0.key : nil }
            return ids.compactMap { box.waiters.removeValue(forKey: $0)?.continuation }
        }
        for continuation in matched {
            continuation.resume(returning: true)
        }
    }

    func waitForDisconnect(of peerKey: NoisePublicKey, timeout: Duration) async -> Bool {
        let waiterID = UUID()
        let timeoutTask = Task {
            try? await Task.sleep(for: timeout)
            self.finishWaiter(waiterID, matched: false)
        }
        defer { timeoutTask.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let registration = state.withLock { box -> Registration in
                    if box.disconnectedKeys.contains(peerKey) {
                        box.endedWaiterIDs.remove(waiterID)
                        return .alreadyDisconnected
                    }
                    if Task.isCancelled || box.endedWaiterIDs.remove(waiterID) != nil {
                        return .ended
                    }
                    box.waiters[waiterID] = (peerKey, continuation)
                    return .waiting
                }
                switch registration {
                case .alreadyDisconnected:
                    continuation.resume(returning: true)
                case .ended:
                    continuation.resume(returning: false)
                case .waiting:
                    break
                }
            }
        } onCancel: {
            self.finishWaiter(waiterID, matched: false)
        }
    }

    private func finishWaiter(_ waiterID: UUID, matched: Bool) {
        let continuation = state.withLock { box -> CheckedContinuation<Bool, Never>? in
            if let entry = box.waiters.removeValue(forKey: waiterID) {
                return entry.continuation
            }
            box.endedWaiterIDs.insert(waiterID)
            return nil
        }
        continuation?.resume(returning: matched)
    }
}

@Suite("Reconnect Message 1 Replay DoS Protection", .loopbackNetwork, .serialized, .timeLimit(.minutes(1)))
struct ReconnectReplayDoSTests {
    @Test(
        "Replayed reconnect message 1 never blocks another peer or pairing [control:reconnect-replay-no-hostbusy]"
    )
    func replayedReconnectMessage1DoesNotBlockOtherPeerOrPairing() async throws {
        let hostKey = NoisePrivateKey()
        let clientAKey = NoisePrivateKey()
        let clientBKey = NoisePrivateKey()
        let clientCKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "cA", name: "iPhone A", publicKey: clientAKey.publicKey, pairedAtUnixSeconds: 100),
            PairedPeer(id: "cB", name: "iPad B", publicKey: clientBKey.publicKey, pairedAtUnixSeconds: 101)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let disconnectLatch = PeerDisconnectLatch()
        await server.setSessionEventHandler { event in
            if case let .disconnected(_, peerPublicKey, _) = event {
                disconnectLatch.recordDisconnect(of: peerPublicKey)
            }
        }
        await installPingEcho(on: server)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let replayedMsg1 = try makeReconnectMessage1(clientKey: clientAKey, hostPublicKey: hostKey.publicKey)
        let heldReconnectReplay = try await openHeldQuicReconnect(port: port, wireMessage1: replayedMsg1)
        defer { Task { await heldReconnectReplay.channel.close() } }

        let clientB = ClientQuicTransport(clientStaticKey: clientBKey)
        let sasB = try await clientB.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        #expect(sasB.count == 6)
        let ping = try ControlMessage.ping(timestampMs: 4201).encode()
        try await clientB.sendFrame(WireFrame(channel: .control, payload: ping))
        let pong = try await clientB.receiveFrame()
        #expect(try ControlMessage.decode(pong.payload) == .pong(timestampMs: 4201))
        await clientB.close()
        let disconnectedB = await disconnectLatch.waitForDisconnect(of: clientBKey.publicKey, timeout: .seconds(2))
        #expect(disconnectedB)
        #expect(await server.activePeerPublicKey == nil)

        let heldBeforePairing = try await openHeldQuicReconnect(port: port, wireMessage1: replayedMsg1)
        defer { Task { await heldBeforePairing.channel.close() } }

        let ticket = await server.beginPairing(mode: .qrCode)
        let clientC = ClientQuicTransport(clientStaticKey: clientCKey)
        defer { Task { await clientC.close() } }
        let sasC = try await clientC.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "MacBook C"
        )
        #expect(sasC.count == 6)
        #expect(try await peerStore.containsPeer(publicKey: clientCKey.publicKey))
    }

    @Test("Replayed Dual-WSS reconnect message 1 without confirmation never blocks another peer")
    func replayedDualWSSReconnectMessage1DoesNotBlockOtherPeer() async throws {
        let hostKey = NoisePrivateKey()
        let clientAKey = NoisePrivateKey()
        let clientBKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "cA", name: "iPhone A", publicKey: clientAKey.publicKey, pairedAtUnixSeconds: 100),
            PairedPeer(id: "cB", name: "iPad B", publicKey: clientBKey.publicKey, pairedAtUnixSeconds: 101)
        ])
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: nil)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let replayedMsg1 = try makeReconnectMessage1(clientKey: clientAKey, hostPublicKey: hostKey.publicKey)
        let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/ws/control"))
        let urlSession = URLSession(configuration: loopbackTestSessionConfig())
        defer { urlSession.invalidateAndCancel() }
        let ws = urlSession.webSocketTask(with: url)
        ws.resume()
        try await ws.send(.data(replayedMsg1))
        guard case let .data(respBytes) = try await ws.receive(),
              case .accepted = try HandshakeServerResponse.decode(respBytes)
        else {
            Issue.record("Expected accepted Noise message 2 on Dual-WSS control lane")
            return
        }

        let clientB = ClientDualWebSocketTransport(clientStaticKey: clientBKey)
        defer { Task { await clientB.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)
        let handshake = try await clientB.connect(
            endpoint: endpoint,
            hostPublicKey: hostKey.publicKey,
            timeoutSeconds: 2.0
        )
        #expect(handshake.shortAuthenticationString.count == 6)
        ws.cancel(with: .normalClosure, reason: nil)
    }

    @Test("Unconfirmed pairing message 1 without confirmation never blocks another paired peer")
    func unconfirmedPairingMessage1DoesNotBlockOtherPeer() async throws {
        let hostKey = NoisePrivateKey()
        let clientBKey = NoisePrivateKey()
        let pairingClientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "cB", name: "iPad B", publicKey: clientBKey.publicKey, pairedAtUnixSeconds: 101)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let ticket = await server.beginPairing(mode: .qrCode)
        var initiator = try HandshakeState(
            pattern: .ikPSK2,
            role: .initiator,
            localStatic: pairingClientKey,
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue,
            preSharedKey: ticket.preSharedKey
        )
        let pairingMsg1 = try HandshakeClientMessage.pairing(
            ticketID: ticket.ticketID,
            noiseMessage1: initiator.writeMessage(payload: Data("Unconfirmed".utf8))
        ).encode()
        let heldPairing = try await openHeldQuicReconnect(port: port, wireMessage1: pairingMsg1)
        defer { Task { await heldPairing.channel.close() } }

        let clientB = ClientQuicTransport(clientStaticKey: clientBKey)
        defer { Task { await clientB.close() } }
        let sas = try await clientB.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        #expect(sas.count == 6)
    }

    @Test("Two unconfirmed reconnects confirming admit only the first winner and reject the second with hostBusy")
    func twoUnconfirmedReconnectsConfirmingAllowOnlyFirstWinner() async throws {
        let hostKey = NoisePrivateKey()
        let clientAKey = NoisePrivateKey()
        let clientBKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "cA", name: "iPhone A", publicKey: clientAKey.publicKey, pairedAtUnixSeconds: 100),
            PairedPeer(id: "cB", name: "iPad B", publicKey: clientBKey.publicKey, pairedAtUnixSeconds: 101)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        var candidateA = try await openPendingQuicReconnect(
            port: port,
            clientKey: clientAKey,
            hostPublicKey: hostKey.publicKey
        )
        let channelA = candidateA.channel
        defer { Task { await channelA.close() } }
        var candidateB = try await openPendingQuicReconnect(
            port: port,
            clientKey: clientBKey,
            hostPublicKey: hostKey.publicKey
        )
        let channelB = candidateB.channel
        defer { Task { await channelB.close() } }

        let confirmB = try candidateB.transport.encrypt(HandshakeConfirmation.clientTag)
        try await candidateB.channel.sendLengthPrefixedCiphertext(confirmB)
        let responseB = try await HandshakeFinalResponse.read(from: candidateB.channel)
        guard case let .ready(encryptedAck) = responseB else {
            Issue.record("Expected ready response for first confirming peer B, got \(responseB)")
            return
        }
        #expect(try candidateB.transport.decrypt(encryptedAck) == HandshakeConfirmation.serverReadyTag)

        let confirmA = try candidateA.transport.encrypt(HandshakeConfirmation.clientTag)
        try await candidateA.channel.sendLengthPrefixedCiphertext(confirmA)
        let responseA = try await HandshakeFinalResponse.read(from: candidateA.channel)
        guard case let .authenticatedRejection(encryptedCode) = responseA else {
            Issue.record("Expected authenticated hostBusy rejection for later confirming peer A, got \(responseA)")
            return
        }
        let code = try decodeServerAuthenticatedRejection(encryptedCode, transport: &candidateA.transport)
        #expect(code == .hostBusy)
    }

    @Test("Revoking a peer during unconfirmed reconnect returns authenticated unauthorizedPeer on confirmation")
    func revokingPeerDuringUnconfirmedReconnectReturnsAuthenticatedUnauthorizedPeer() async throws {
        let hostKey = NoisePrivateKey()
        let clientAKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "cA", name: "iPhone A", publicKey: clientAKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        var candidate = try await openPendingQuicReconnect(
            port: port,
            clientKey: clientAKey,
            hostPublicKey: hostKey.publicKey
        )
        let candidateChannel = candidate.channel
        defer { Task { await candidateChannel.close() } }

        try await server.revokePeer(publicKey: clientAKey.publicKey)

        let confirm = try candidate.transport.encrypt(HandshakeConfirmation.clientTag)
        try await candidate.channel.sendLengthPrefixedCiphertext(confirm)
        let response = try await HandshakeFinalResponse.read(from: candidate.channel)
        guard case let .authenticatedRejection(encryptedCode) = response else {
            Issue.record("Expected authenticated unauthorizedPeer rejection, got \(response)")
            return
        }
        let code = try decodeServerAuthenticatedRejection(encryptedCode, transport: &candidate.transport)
        #expect(code == .unauthorizedPeer)
        #expect(await server.activePeerPublicKey == nil)
    }

    @Test(
        "Pure HandshakeSlotPolicyState evaluates admission precedence [control:handshake-slot-policy-laws]"
    )
    func handshakeSlotPolicyEvaluatesAdmissionPrecedence() {
        let peerA = NoisePrivateKey().publicKey
        let peerB = NoisePrivateKey().publicKey

        let openState = HandshakeSlotPolicyState(
            isListenerEpochValid: true,
            isRejectingNewSessionsForUpdate: false,
            isPeerRevoking: false,
            isPeerRevoked: false,
            confirmedPendingPeerKeys: [],
            activePeerKey: nil
        )
        #expect(openState.evaluateAdmission(for: peerA).isSuccess)
        #expect(openState.evaluateAdmission(for: peerB).isSuccess)

        let confirmedPendingA = HandshakeSlotPolicyState(
            isListenerEpochValid: true,
            isRejectingNewSessionsForUpdate: false,
            isPeerRevoking: false,
            isPeerRevoked: false,
            confirmedPendingPeerKeys: [peerA],
            activePeerKey: nil
        )
        #expect(confirmedPendingA.evaluateAdmission(for: peerA).isSuccess)
        #expect(confirmedPendingA.evaluateAdmission(for: peerB).failureError == .hostBusy)

        let activeA = HandshakeSlotPolicyState(
            isListenerEpochValid: true,
            isRejectingNewSessionsForUpdate: false,
            isPeerRevoking: false,
            isPeerRevoked: false,
            confirmedPendingPeerKeys: [],
            activePeerKey: peerA
        )
        #expect(activeA.evaluateAdmission(for: peerA).isSuccess)
        #expect(activeA.evaluateAdmission(for: peerB).failureError == .hostBusy)

        let revokedWhileBusy = HandshakeSlotPolicyState(
            isListenerEpochValid: true,
            isRejectingNewSessionsForUpdate: false,
            isPeerRevoking: false,
            isPeerRevoked: true,
            confirmedPendingPeerKeys: [peerA],
            activePeerKey: peerA
        )
        #expect(revokedWhileBusy.evaluateAdmission(for: peerB).failureError == .unauthorizedPeer)

        let staleEpoch = HandshakeSlotPolicyState(
            isListenerEpochValid: false,
            isRejectingNewSessionsForUpdate: false,
            isPeerRevoking: true,
            isPeerRevoked: true,
            confirmedPendingPeerKeys: [peerA],
            activePeerKey: peerA
        )
        #expect(staleEpoch.evaluateAdmission(for: peerB).failureError == .connectionClosed)
    }
}

private extension Result where Success == Void, Failure == NetworkAdapterError {
    var isSuccess: Bool {
        if case .success = self {
            return true
        }
        return false
    }

    var failureError: NetworkAdapterError? {
        if case let .failure(error) = self {
            return error
        }
        return nil
    }
}

private extension ReconnectReplayDoSTests {
    struct PendingQuicReconnect {
        let channel: QuicStreamChannel
        var transport: TransportSession
    }

    func makeReconnectMessage1(clientKey: NoisePrivateKey, hostPublicKey: NoisePublicKey) throws -> Data {
        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostPublicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let msg1 = try initiator.writeMessage()
        return try HandshakeClientMessage.reconnect(noiseMessage1: msg1).encode()
    }

    func openHeldQuicReconnect(
        port: UInt16,
        wireMessage1: Data
    ) async throws -> (channel: QuicStreamChannel, message2: Data) {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.replay-dos-\(UUID().uuidString)")
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
        let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
        try await waitUntilConnectionReady(connection, queue: queue)
        let channel = QuicStreamChannel(connection: connection)
        try await channel.sendRaw(wireMessage1)
        let response = try await HandshakeServerResponse.read(from: channel)
        guard case let .accepted(message2) = response else {
            await channel.close()
            throw NetworkAdapterError.invalidHandshakeHeader
        }
        return (channel, message2)
    }

    func openPendingQuicReconnect(
        port: UInt16,
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey
    ) async throws -> PendingQuicReconnect {
        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostPublicKey,
            prologue: HostQuicConfiguration.protocolPrologue
        )
        let wire = try HandshakeClientMessage.reconnect(noiseMessage1: initiator.writeMessage()).encode()
        let held = try await openHeldQuicReconnect(port: port, wireMessage1: wire)
        _ = try initiator.readMessage(held.message2)
        let transport = try initiator.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        return PendingQuicReconnect(channel: held.channel, transport: transport)
    }

    func installPingEcho(on server: HostQuicServer) async {
        await server.setFrameHandler { sessionID, action, arbiter in
            guard case let .acceptControl(.ping(ts)) = action,
                  let pong = try? ControlMessage.pong(timestampMs: ts).encode(),
                  let frame = try? WireFrame(channel: .control, payload: pong)
            else {
                return
            }
            try? await arbiter.sendFrame(frame, forSession: sessionID)
        }
    }
}
