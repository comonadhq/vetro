import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("A pairing over Cloudflare waits for the owner of the Mac", .loopbackNetwork, .timeLimit(.minutes(1)))
struct CloudflarePairingWaitTests {
    /// Both waits run at the same time, so the test takes the time of one.
    @Test("An answer of the owner after the connection limit still counts [control:cf-late-approval]")
    func lateAnswerCounts() async throws {
        async let approval: Void = lateApprovalStillPairs()
        async let denial: Void = lateDenialGivesTheDenial()
        _ = try await (approval, denial)
    }

    private func lateApprovalStillPairs() async throws {
        let mac = try await WaitingMac.start(answer: true, afterSeconds: 0.8)
        defer { Task { await mac.server.stop() } }
        let shownCode = Mutex<String?>(nil)

        let result = try await mac.pair(connectionLimitSeconds: 0.5) { code in shownCode.withLock { $0 = code } }

        #expect(shownCode.withLock { $0 } == result.shortAuthenticationString)
        #expect(try await mac.peerStore.loadPeers().count == 1)
    }

    private func lateDenialGivesTheDenial() async throws {
        let mac = try await WaitingMac.start(answer: false, afterSeconds: 0.8)
        defer { Task { await mac.server.stop() } }

        await #expect(throws: NetworkAdapterError.quickTunnelApprovalDenied) {
            _ = try await mac.pair(connectionLimitSeconds: 0.5) { _ in }
        }
        #expect(try await mac.peerStore.loadPeers().isEmpty)
    }

    @Test("Both sides keep the quiet connection in use while the phone waits [control:cf-approval-ping]")
    func bothSidesKeepTheConnectionInUse() async throws {
        let relay = try await CountingRelay.start()
        let mac = try await WaitingMac.start { await relay.carriesThreePings() }
        defer { Task { await mac.server.stop() } }
        await relay.connect(to: mac.port)
        defer { relay.stop() }

        _ = try await mac.pair(connectionLimitSeconds: 5, pingSeconds: 0.05, port: relay.port) { _ in }

        #expect(try await mac.peerStore.loadPeers().count == 1)
    }

    @Test("A phone that leaves ends the question on the Mac [control:cf-phone-leaves]")
    func phoneThatLeavesEndsTheQuestion() async throws {
        let (questions, question) = AsyncStream.makeStream(of: Void.self)
        let mac = try await WaitingMac.start(answer: true, afterSeconds: 20) { question.yield() }
        defer { Task { await mac.server.stop() } }
        let pairing = Task { try await mac.pair(connectionLimitSeconds: 5) { _ in } }
        var asked = questions.makeAsyncIterator()
        await asked.next()

        let start = ContinuousClock.now
        await mac.client.close()
        await asked.next()

        #expect(ContinuousClock.now - start < .seconds(3))
        #expect(await pairing.result.failure != nil)
        #expect(try await mac.peerStore.loadPeers().isEmpty)
    }

    @Test("A Mac that answers nothing before the code ends the pairing at the connection limit")
    func silentMacEndsAtTheConnectionLimit() async throws {
        let relay = try await CountingRelay.start()
        defer { relay.stop() }
        let client = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        let start = ContinuousClock.now

        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            _ = try await client.pair(
                endpoint: DualWebSocketEndpoint(loopbackPort: relay.port, isQuickTunnel: true),
                hostPublicKey: NoisePrivateKey().publicKey,
                ticketID: Data(repeating: 1, count: 16),
                preSharedKey: NoisePreSharedKey.generate(),
                timeoutSeconds: 0.3
            ) { _ in }
        }

        #expect(ContinuousClock.now - start < .seconds(5))
    }
}

private struct WaitingMac {
    let server: HostDualWebSocketServer
    let peerStore: InMemoryPeerStore
    let hostKey: NoisePrivateKey
    let port: UInt16
    let client = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())

    static func start(
        answer: Bool,
        afterSeconds: Double,
        onQuestion: @escaping @Sendable () -> Void = {}
    ) async throws -> Self {
        try await start {
            onQuestion()
            try? await Task.sleep(for: .seconds(afterSeconds))
            onQuestion()
            return answer && !Task.isCancelled
        }
    }

    static func start(answer: @escaping @Sendable () async -> Bool) async throws -> Self {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .quickTunnel(
                guard: QuickTunnelGuard(isEnabled: true, requiresHostApproval: true, maxIdleSeconds: 120),
                startedAtUnixSeconds: Int64(Date().timeIntervalSince1970)
            ),
            quickTunnelApprovalVerifier: { _ in await answer() }
        )
        return try await Self(server: server, peerStore: peerStore, hostKey: hostKey, port: server.listen(port: 0))
    }

    func pair(
        connectionLimitSeconds: TimeInterval,
        pingSeconds: TimeInterval = 20,
        port relayPort: UInt16? = nil,
        onProvisionalSAS: @escaping ClientQuicTransport.ProvisionalSASObserver
    ) async throws -> DualWebSocketHandshakeResult {
        let ticket = await server.arbiter.beginPairing(mode: .qrCode)
        return try await client.pair(
            endpoint: DualWebSocketEndpoint(loopbackPort: relayPort ?? port, isQuickTunnel: true),
            hostPublicKey: hostKey.publicKey,
            ticketID: ticket.ticketID,
            preSharedKey: ticket.preSharedKey,
            timeoutSeconds: connectionLimitSeconds,
            approvalWait: PairingApprovalWait(seconds: 10, pingSeconds: pingSeconds),
            onProvisionalSAS: onProvisionalSAS
        )
    }
}

private final class CountingRelay: Sendable {
    private static let pingFrameBytes = 6
    private static let pongFrameBytes = 2

    private let listener: NWListener
    private let macPort = Mutex<UInt16?>(nil)
    private let count = Mutex((toTheMac: 0, toThePhone: 0))
    private let connections = Mutex<[NWConnection]>([])
    let port: UInt16

    private init(listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    static func start() async throws -> CountingRelay {
        let listener = try NWListener(using: .tcp, on: .any)
        let relayBox = Mutex<CountingRelay?>(nil)
        listener.newConnectionHandler = { phone in relayBox.withLock { $0 }?.accept(phone) }
        let port: UInt16 = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                if state == .ready {
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                }
            }
            listener.start(queue: .global())
        }
        let relay = CountingRelay(listener: listener, port: port)
        relayBox.withLock { $0 = relay }
        return relay
    }

    func connect(to port: UInt16) async {
        macPort.withLock { $0 = port }
    }

    func carriesThreePings() async -> Bool {
        let atTheQuestion = count.withLock { $0 }
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline, !Task.isCancelled {
            let now = count.withLock { $0 }
            if now.toTheMac >= atTheQuestion.toTheMac + 3 * Self.pingFrameBytes,
               now.toThePhone >= atTheQuestion.toThePhone + 3 * Self.pongFrameBytes {
                return true
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func stop() {
        listener.cancel()
        connections.withLock { $0 }.forEach { $0.cancel() }
    }

    private func accept(_ phone: NWConnection) {
        connections.withLock { $0.append(phone) }
        phone.start(queue: .global())
        guard let port = macPort.withLock({ $0 }), let mac = try? loopbackTCPConnection(toPort: port) else {
            return
        }
        connections.withLock { $0.append(mac) }
        mac.start(queue: .global())
        copy(from: phone, to: mac) { [weak self] bytes in self?.count.withLock { $0.toTheMac += bytes } }
        copy(from: mac, to: phone) { [weak self] bytes in self?.count.withLock { $0.toThePhone += bytes } }
    }

    private func copy(from source: NWConnection, to target: NWConnection, note: @escaping @Sendable (Int) -> Void) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            if let data, !data.isEmpty {
                note(data.count)
                target.send(content: data, completion: .contentProcessed { _ in })
            }
            guard !isComplete, error == nil else {
                target.cancel()
                return
            }
            self?.copy(from: source, to: target, note: note)
        }
    }
}

private extension Result {
    var failure: Failure? {
        guard case let .failure(error) = self else {
            return nil
        }
        return error
    }
}
