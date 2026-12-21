import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

struct TailnetRelayTestHost: Sendable {
    let arbiter: HostSessionArbiter
    let driver: FakeTailnetNodeDriver
    let server: HostQuicServer

    func stop(with other: HostQuicServer? = nil) async {
        await other?.stop()
        await server.stop()
        await arbiter.stopAll()
    }

    func withStartedPort<T>(
        extraServer: HostQuicServer? = nil,
        _ body: (UInt16) async throws -> T
    ) async throws -> T {
        let port = try await server.listen()
        do {
            let value = try await body(port)
            await stop(with: extraServer)
            return value
        } catch {
            await stop(with: extraServer)
            throw error
        }
    }
}

extension ClientQuicTransport {
    func withCleanup<T>(_ body: (ClientQuicTransport) async throws -> T) async throws -> T {
        do {
            let value = try await body(self)
            await close()
            return value
        } catch {
            await close()
            throw error
        }
    }
}

func makeTailnetRelayHost(
    hostKey: NoisePrivateKey,
    peerStore: any PeerStore,
    verifier: (any TailnetPeerVerifier)?,
    policy: TailscalePeerPolicy? = .anyOnlineTailnetPeer,
    peerAddress: String
) -> TailnetRelayTestHost {
    let config = HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true)
    let arbiter = HostSessionArbiter(
        hostStaticKey: hostKey,
        peerStore: peerStore,
        defaultInputEnabled: config.defaultInputEnabled,
        tailnetPeerVerifier: verifier,
        tailscalePeerPolicy: policy
    )
    let driver = FakeTailnetNodeDriver(relaySources: everyLoopbackPort(from: peerAddress))
    let server = HostQuicServer(arbiter: arbiter, configuration: config, ingress: .tailnetRelay(driver))
    return TailnetRelayTestHost(arbiter: arbiter, driver: driver, server: server)
}

func expectRejectedTailscalePairing(
    _ port: UInt16,
    _ hostKey: NoisePublicKey,
    _ psk: NoisePreSharedKey,
    _ expectedError: NetworkAdapterError
) async throws {
    let client = ClientQuicTransport()
    await #expect(throws: expectedError) {
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey,
            preSharedKey: psk,
            clientName: "Rejected Phone"
        )
    }
    await client.close()
}

func installPingEchoHandler(
    on server: HostQuicServer,
    onPing: @escaping @Sendable (UInt64) -> Void
) async {
    await server.setFrameHandler { sessionID, action, host in
        if case let .acceptControl(.ping(ts)) = action {
            onPing(ts)
            if let payload = try? ControlMessage.pong(timestampMs: ts).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
        }
    }
}

func assertFreeExtraHostConnectionCheck(_ results: [RouteDiagnosticResult]) {
    #expect(results.count == 3)
    #expect(results.first?.status.isReachable == true)
    #expect(results.dropFirst().map(\.status) == [
        ConnectionCheckEngine.tierRestrictedStatus(for: .extraHost),
        ConnectionCheckEngine.tierRestrictedStatus(for: .cloudflareTunnel)
    ])
}

func assertFreeIncludedHostConnectionCheck(_ results: [RouteDiagnosticResult]) {
    #expect(results.count == 3)
    #expect(results.prefix(2).map(\.status.isReachable) == [true, true])
    #expect(results.last?.status == ConnectionCheckEngine.tierRestrictedStatus(for: .cloudflareTunnel))
}

func assertPersonalConnectionCheck(_ results: [RouteDiagnosticResult]) {
    guard case .reachable = results[1].status else {
        Issue.record("Expected Tailscale route reachable for Personal tier, got \(results[1].status)")
        return
    }
    guard case .reachable = results[2].status else {
        Issue.record("Expected Cloudflare Dual-WSS route reachable for Personal tier, got \(results[2].status)")
        return
    }
}

actor StubTailnetPeerVerifier: TailnetPeerVerifier {
    private let whoisByAddress: [String: Result<TailscalePeerIdentity, NetworkAdapterError>]
    private(set) var whoisCallCount = 0

    init(whoisByAddress: [String: Result<TailscalePeerIdentity, NetworkAdapterError>]) {
        self.whoisByAddress = whoisByAddress
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        whoisCallCount += 1
        let normalized = TailscaleAddressClassifier.normalizeIPAddress(remoteAddress)
        if let result = whoisByAddress[normalized] {
            return try result.get()
        }
        throw .tailscalePeerDenied("unknown peer \(normalized)")
    }
}

enum GateWaitOutcome: Equatable, Sendable {
    case entered
    case aborted
    case cancelled
    case timedOut
}

final class GateEntryLatch: Sendable {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<GateWaitOutcome, Never>
    }

    private struct State {
        var entered = false
        var aborted = false
        var waiters: [Waiter] = []
        var timers: [UUID: Task<Void, Never>] = [:]
    }

    private let state = Mutex(State())

    var waiterCount: Int {
        state.withLock { $0.waiters.count }
    }

    func wait<C: Clock>(
        timeout: Duration = .seconds(5),
        clock: C = ContinuousClock()
    ) async -> GateWaitOutcome where C.Duration == Duration {
        guard !Task.isCancelled else {
            return .cancelled
        }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let immediate: GateWaitOutcome? = state.withLock { state in
                    if state.entered {
                        return .entered
                    }
                    if state.aborted {
                        return .aborted
                    }
                    if Task.isCancelled {
                        return .cancelled
                    }
                    state.waiters.append(Waiter(id: waiterID, continuation: continuation))
                    return nil
                }
                if let immediate {
                    continuation.resume(returning: immediate)
                    return
                }
                let timer = Task { [weak self] in
                    do {
                        try await clock.sleep(for: timeout)
                    } catch {
                        return
                    }
                    self?.finishWaiter(id: waiterID, outcome: .timedOut)
                }
                let stillWaiting = state.withLock { state -> Bool in
                    guard state.waiters.contains(where: { $0.id == waiterID }) else {
                        return false
                    }
                    state.timers[waiterID] = timer
                    return true
                }
                if !stillWaiting {
                    timer.cancel()
                }
            }
        } onCancel: {
            self.finishWaiter(id: waiterID, outcome: .cancelled)
        }
    }

    func signalEntered() {
        let (waiters, timers) = state.withLock { state -> ([Waiter], [Task<Void, Never>]) in
            state.entered = true
            let pending = state.waiters
            let activeTimers = Array(state.timers.values)
            state.waiters.removeAll()
            state.timers.removeAll()
            return (pending, activeTimers)
        }
        timers.forEach { $0.cancel() }
        waiters.forEach { $0.continuation.resume(returning: .entered) }
    }

    func abortWait() {
        let (waiters, timers) = state.withLock { state -> ([Waiter], [Task<Void, Never>]) in
            state.aborted = true
            let pending = state.waiters
            let activeTimers = Array(state.timers.values)
            state.waiters.removeAll()
            state.timers.removeAll()
            return (pending, activeTimers)
        }
        timers.forEach { $0.cancel() }
        waiters.forEach { $0.continuation.resume(returning: .aborted) }
    }

    private func finishWaiter(id: UUID, outcome: GateWaitOutcome) {
        let (waiter, timer) = state.withLock { state -> (Waiter?, Task<Void, Never>?) in
            let timer = state.timers.removeValue(forKey: id)
            guard let index = state.waiters.firstIndex(where: { $0.id == id }) else {
                return (nil, timer)
            }
            return (state.waiters.remove(at: index), timer)
        }
        timer?.cancel()
        waiter?.continuation.resume(returning: outcome)
    }
}

final class GatedWhoisPeerVerifier: TailnetPeerVerifier, Sendable {
    private struct ReleaseWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var released = false
        var releaseWaiters: [ReleaseWaiter] = []
    }

    private let entryLatch = GateEntryLatch()
    private let state = Mutex(State())

    var enteredWaiterCount: Int {
        entryLatch.waiterCount
    }

    func waitUntilWhoisEntered<C: Clock>(
        timeout: Duration = .seconds(5),
        clock: C = ContinuousClock()
    ) async -> GateWaitOutcome where C.Duration == Duration {
        await entryLatch.wait(timeout: timeout, clock: clock)
    }

    func abortWait() {
        entryLatch.abortWait()
    }

    func releaseWhois() {
        let waiters = state.withLock { state -> [ReleaseWaiter] in
            state.released = true
            let pending = state.releaseWaiters
            state.releaseWaiters.removeAll()
            return pending
        }
        for waiter in waiters {
            waiter.continuation.resume()
        }
    }

    func whois(remoteAddress _: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        entryLatch.signalEntered()
        let releaseID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let ready = state.withLock { state -> Bool in
                    if state.released || Task.isCancelled {
                        return true
                    }
                    state.releaseWaiters.append(ReleaseWaiter(id: releaseID, continuation: continuation))
                    return false
                }
                if ready {
                    continuation.resume()
                }
            }
        } onCancel: {
            self.finishReleaseWaiter(id: releaseID)
        }
        if Task.isCancelled {
            throw .connectionClosed
        }
        return TailscalePeerIdentity(nodeID: "n-gated", loginName: "alex@example.com", isOnline: true)
    }

    private func finishReleaseWaiter(id: UUID) {
        let waiter = state.withLock { state -> ReleaseWaiter? in
            guard let index = state.releaseWaiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return state.releaseWaiters.remove(at: index)
        }
        waiter?.continuation.resume()
    }
}

final class ManualApprovalGate: Sendable {
    private struct BoolWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private struct State {
        var aborted = false
        var decision: Bool?
        var decisionWaiters: [BoolWaiter] = []
    }

    private let entryLatch = GateEntryLatch()
    private let state = Mutex(State())

    var enteredWaiterCount: Int {
        entryLatch.waiterCount
    }

    var decisionWaiterCount: Int {
        state.withLock { $0.decisionWaiters.count }
    }

    func waitForDecision() async -> Bool {
        entryLatch.signalEntered()
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let immediate: Bool? = state.withLock { state in
                    if let decision = state.decision {
                        return decision
                    }
                    if state.aborted || Task.isCancelled {
                        return false
                    }
                    state.decisionWaiters.append(BoolWaiter(id: waiterID, continuation: continuation))
                    return nil
                }
                if let immediate {
                    continuation.resume(returning: immediate)
                }
            }
        } onCancel: {
            self.finishDecisionWaiter(id: waiterID, result: false)
        }
    }

    func waitUntilEntered<C: Clock>(
        timeout: Duration = .seconds(5),
        clock: C = ContinuousClock()
    ) async -> GateWaitOutcome where C.Duration == Duration {
        await entryLatch.wait(timeout: timeout, clock: clock)
    }

    func abortWait() {
        entryLatch.abortWait()
        let decisionWaiters = state.withLock { state -> [BoolWaiter] in
            state.aborted = true
            let decisions = state.decisionWaiters
            state.decisionWaiters.removeAll()
            return decisions
        }
        for waiter in decisionWaiters {
            waiter.continuation.resume(returning: false)
        }
    }

    func resolve(approved: Bool) {
        let waiters = state.withLock { state -> [BoolWaiter] in
            state.decision = approved
            let pending = state.decisionWaiters
            state.decisionWaiters.removeAll()
            return pending
        }
        for waiter in waiters {
            waiter.continuation.resume(returning: approved)
        }
    }

    private func finishDecisionWaiter(id: UUID, result: Bool) {
        let waiter = state.withLock { state -> BoolWaiter? in
            guard let index = state.decisionWaiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return state.decisionWaiters.remove(at: index)
        }
        waiter?.continuation.resume(returning: result)
    }
}

actor MutableWhoisPeerVerifier: TailnetPeerVerifier {
    private var identities: [String: TailscalePeerIdentity]
    private var gatedAddress: String?
    private var gate: ReadyDeliveryGate?
    private(set) var whoisCallCount = 0

    init(identities: [String: TailscalePeerIdentity]) {
        self.identities = identities
    }

    func setIdentity(for address: String, identity: TailscalePeerIdentity) {
        identities[address] = identity
    }

    func armGate(for address: String, gate: ReadyDeliveryGate) {
        gatedAddress = address
        self.gate = gate
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        whoisCallCount += 1
        if gatedAddress == remoteAddress, let armedGate = gate {
            gatedAddress = nil
            gate = nil
            await armedGate.enterAndWait()
            if Task.isCancelled {
                throw .connectionClosed
            }
        }
        guard let identity = identities[remoteAddress] else {
            throw .tailscalePeerDenied("unknown peer \(remoteAddress)")
        }
        return identity
    }
}

func assertTailscalePairThenLANConnect(
    relay: TailnetRelayTestHost,
    ports: (relay: UInt16, lan: UInt16),
    peerStore: InMemoryPeerStore,
    verifier: StubTailnetPeerVerifier,
    connectedKinds: borrowing Mutex<[PeerTransportKind]>
) async throws {
    let ticket = await relay.arbiter.beginPairing(mode: .qrCode)
    let hostPublicKey = await relay.server.hostStaticKey.publicKey
    let denied = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
    try await expectRejectedTailscalePairing(ports.relay, hostPublicKey, ticket.preSharedKey, denied)
    #expect(try await peerStore.loadPeers().isEmpty)
    #expect(await verifier.whoisCallCount == 1)

    relay.driver.reassignRelaySources(everyLoopbackPort(from: "100.80.12.10"))
    try await ClientQuicTransport().withCleanup { client in
        _ = try await client.pair(
            host: "127.0.0.1",
            port: ports.relay,
            hostPublicKey: hostPublicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        #expect(try await peerStore.loadPeers().count == 1)
        try await waitForNetworkTestCondition(label: "tailscale") { connectedKinds.withLock { $0.count >= 1 } }
        #expect(connectedKinds.withLock { $0.last } == .tailscaleDirect)
        await client.close()

        let whoisBeforeLAN = await verifier.whoisCallCount
        _ = try await client.connect(host: "127.0.0.1", port: ports.lan, hostPublicKey: hostPublicKey)
        #expect(await verifier.whoisCallCount == whoisBeforeLAN)
        try await waitForNetworkTestCondition(label: "LAN") { connectedKinds.withLock { $0.count >= 2 } }
        #expect(connectedKinds.withLock { $0.last } == .localNetwork)
    }
}
