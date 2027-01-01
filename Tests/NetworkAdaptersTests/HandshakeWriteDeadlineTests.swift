import CoreProtocol
import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Handshake write deadlines of the Host")
struct HandshakeWriteDeadlineTests {
    struct StalledWrite: Sendable {
        let name: String
        let mode: HandshakeWireMode
        let isPaired: Bool
        let stalledSend: Int

        init(_ name: String, _ mode: HandshakeWireMode, isPaired: Bool = true, stalledSend: Int) {
            self.name = name
            self.mode = mode
            self.isPaired = isPaired
            self.stalledSend = stalledSend
        }

        var failure: NetworkAdapterError {
            isPaired ? .requestTimedOut : .unauthorizedPeer
        }
    }

    static let stalledWrites = [
        StalledWrite("quick power message 2", .powerAction, stalledSend: 1),
        StalledWrite("quick power ready", .powerAction, stalledSend: 2),
        StalledWrite("message 2 before a rejection", .powerAction, isPaired: false, stalledSend: 1),
        StalledWrite("rejection", .powerAction, isPaired: false, stalledSend: 2),
        StalledWrite("status message 2", .status, stalledSend: 1),
        StalledWrite("status ready", .status, stalledSend: 2),
        StalledWrite("word line message 2", .wordLine, stalledSend: 1),
        StalledWrite("word line ready", .wordLine, stalledSend: 2),
        StalledWrite("reconnect message 2", .reconnect, stalledSend: 1),
        StalledWrite("reconnect ready", .reconnect, stalledSend: 2),
        StalledWrite("probe message 2", .probe, stalledSend: 1),
        StalledWrite("probe ready", .probe, stalledSend: 2)
    ]

    /// The writes stall at the same time, so the test waits for one limit and not for twelve.
    @Test("A Client that stops to read ends each handshake write at the limit [control:handshake-write-limit]")
    func stalledHandshakeWritesEnd() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for write in Self.stalledWrites {
                group.addTask { try await checkStalledWrite(write) }
            }
            try await group.waitForAll()
        }
    }

    private func checkStalledWrite(_ write: StalledWrite) async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: write.isPaired ? [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
            ] : []),
            handshakeTimeoutSeconds: 0.5,
            controlHeartbeatPolicy: .disabled
        )
        await arbiter.setWordLineHandler { _ in }
        let route = await registerSyntheticRoute(on: arbiter)
        let channel = try StalledHandshakeChannel(
            clientKey: clientKey,
            hostPublicKey: hostKey.publicKey,
            confirmationTag: confirmationTag(write.mode),
            stalledSend: write.stalledSend,
            clientPayload: write.mode.sealedKind
        )
        let message = clientMessage(write.mode, noiseMessage1: channel.noiseMessage1)

        let handshake = Task { () -> NetworkAdapterError? in
            do throws(NetworkAdapterError) {
                _ = try await arbiter.authenticateClientMessage(message, routeContext: route, on: channel)
                return nil
            } catch {
                return error
            }
        }
        let endedAlone = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 5.0) { await channel.isClosed }
        await channel.close()

        #expect(endedAlone, "\(write.name)")
        #expect(await handshake.value == write.failure, "\(write.name)")
        #expect(await channel.sendCount == write.stalledSend, "\(write.name)")
    }

    @Test("A Client that stops to read ends a rejection before the encryption at the limit")
    func stalledUnverifiedRejectionEnds() async throws {
        let arbiter = HostSessionArbiter(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore(),
            handshakeTimeoutSeconds: 0.1
        )
        let channel = try StalledHandshakeChannel(
            clientKey: NoisePrivateKey(),
            hostPublicKey: NoisePrivateKey().publicKey,
            confirmationTag: HandshakeConfirmation.clientTag,
            stalledSend: 1
        )

        let rejection = Task { await arbiter.sendUnverifiedRejection(of: .invalidHandshakeHeader, on: channel) }
        let endedAlone = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 5.0) { await channel.isClosed }
        await channel.close()
        await rejection.value

        #expect(endedAlone)
        #expect(await channel.sendCount == 1)
    }

    private func registerSyntheticRoute(on arbiter: HostSessionArbiter) async -> PeerRouteContext {
        let listenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: listenerID)
        return PeerRouteContext(
            listenerID: listenerID,
            acceptedEpoch: 1,
            transportKind: .localNetwork,
            remoteAddress: nil,
            tailscalePeerIdentity: nil,
            tailscaleLocalAPIGeneration: nil,
            requiresQuickTunnelApproval: false
        )
    }

    private func confirmationTag(_ mode: HandshakeWireMode) -> Data {
        switch mode {
        case .powerAction: HandshakeConfirmation.powerActionClientTag
        case .status: HandshakeConfirmation.statusClientTag
        case .wordLine: HandshakeConfirmation.wordLineClientTag
        case .pairing, .reconnect, .probe: HandshakeConfirmation.clientTag
        }
    }

    private func clientMessage(_ mode: HandshakeWireMode, noiseMessage1: Data) -> HandshakeClientMessage {
        switch mode {
        case .pairing:
            .pairing(ticketID: Data(count: PairingTicket.ticketIDByteCount), noiseMessage1: noiseMessage1)
        case .reconnect:
            .reconnect(noiseMessage1: noiseMessage1)
        case .probe:
            .probe(noiseMessage1: noiseMessage1)
        case .powerAction:
            .powerAction(noiseMessage1: noiseMessage1)
        case .status:
            .status(noiseMessage1: noiseMessage1)
        case .wordLine:
            .wordLine(noiseMessage1: noiseMessage1)
        }
    }
}

actor StalledHandshakeChannel: HostSessionWireChannel {
    let noiseMessage1: Data
    private(set) var sendCount = 0
    private(set) var isClosed = false

    private let confirmationTag: Data
    private let stalledSend: Int?
    private var initiator: HandshakeState
    private var session: TransportSession?
    private var stalledWriter: CheckedContinuation<Void, Never>?
    private var waitingReader: CheckedContinuation<Void, Never>?

    init(
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey,
        confirmationTag: Data,
        stalledSend: Int?,
        transportKind: PeerTransportKind = .localNetwork,
        clientPayload: Data = Data()
    ) throws {
        self.confirmationTag = confirmationTag
        self.stalledSend = stalledSend
        var initiator = try HandshakeState(
            pattern: .ik,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostPublicKey,
            prologue: transportKind.noisePrologue,
            preSharedKey: nil
        )
        noiseMessage1 = try initiator.writeMessage(payload: clientPayload)
        self.initiator = initiator
    }

    func sendHandshakeBytes(_ data: Data) async throws(NetworkAdapterError) {
        sendCount += 1
        if sendCount == stalledSend, !isClosed {
            await withCheckedContinuation { stalledWriter = $0 }
        }
        guard !isClosed else {
            throw .connectionClosed
        }
        guard session == nil, case let .accepted(noiseMessage2) = try HandshakeServerResponse.decode(data) else {
            return
        }
        do {
            _ = try initiator.readMessage(noiseMessage2)
            session = try initiator.finalize(maxPayloadBytes: QuicStreamChannel.maxPlaintextFrameBytes)
        } catch {
            throw .noise(error)
        }
    }

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        guard var current = session else {
            throw .connectionClosed
        }
        defer { session = current }
        do {
            return try current.encrypt(confirmationTag)
        } catch {
            throw .noise(error)
        }
    }

    func sendEncryptedFrame(
        _: Data,
        performAuthorizedSubmit: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        performAuthorizedSubmit? {} ?? true
    }

    func sendSelectedEncryptedFrame(_: @escaping SelectedCiphertextSubmit) async throws(NetworkAdapterError) {}

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        if !isClosed {
            await withCheckedContinuation { waitingReader = $0 }
        }
        throw .connectionClosed
    }

    func setDisconnectHandler(_: (@Sendable () -> Void)?) async {}

    func close() async {
        isClosed = true
        stalledWriter?.resume()
        stalledWriter = nil
        waitingReader?.resume()
        waitingReader = nil
    }
}
