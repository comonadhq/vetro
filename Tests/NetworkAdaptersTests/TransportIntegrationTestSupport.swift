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

final class GatedWhoisPeerVerifier: TailnetPeerVerifier, Sendable {
    private struct EnteredWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private struct ReleaseWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var entered = false
        var aborted = false
        var released = false
        var enteredWaiters: [EnteredWaiter] = []
        var releaseWaiters: [ReleaseWaiter] = []
    }

    private let state = Mutex(State())

    var enteredWaiterCount: Int {
        state.withLock { $0.enteredWaiters.count }
    }

    func waitUntilWhoisEntered(timeout: Duration = .seconds(5)) async -> Bool {
        guard !Task.isCancelled else {
            return false
        }
        let waiterID = UUID()
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            self?.finishEnteredWaiter(id: waiterID, result: false)
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let immediate: Bool? = state.withLock { state in
                    if state.entered {
                        return true
                    }
                    if state.aborted || Task.isCancelled {
                        return false
                    }
                    state.enteredWaiters.append(EnteredWaiter(id: waiterID, continuation: continuation))
                    return nil
                }
                if let immediate {
                    continuation.resume(returning: immediate)
                }
            }
        } onCancel: {
            self.finishEnteredWaiter(id: waiterID, result: false)
        }
    }

    func abortWait() {
        let waiters = state.withLock { state -> [EnteredWaiter] in
            state.aborted = true
            let pending = state.enteredWaiters
            state.enteredWaiters.removeAll()
            return pending
        }
        for waiter in waiters {
            waiter.continuation.resume(returning: false)
        }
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
        let enteredWaiters = state.withLock { state -> [EnteredWaiter] in
            state.entered = true
            let pending = state.enteredWaiters
            state.enteredWaiters.removeAll()
            return pending
        }
        for waiter in enteredWaiters {
            waiter.continuation.resume(returning: true)
        }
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

    private func finishEnteredWaiter(id: UUID, result: Bool) {
        let waiter = state.withLock { state -> EnteredWaiter? in
            guard let index = state.enteredWaiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return state.enteredWaiters.remove(at: index)
        }
        waiter?.continuation.resume(returning: result)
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
        var entered = false
        var aborted = false
        var decision: Bool?
        var enteredWaiters: [BoolWaiter] = []
        var decisionWaiters: [BoolWaiter] = []
    }

    private let state = Mutex(State())

    var enteredWaiterCount: Int {
        state.withLock { $0.enteredWaiters.count }
    }

    var decisionWaiterCount: Int {
        state.withLock { $0.decisionWaiters.count }
    }

    func waitForDecision() async -> Bool {
        let enteredWaiters = state.withLock { state -> [BoolWaiter] in
            state.entered = true
            let pending = state.enteredWaiters
            state.enteredWaiters.removeAll()
            return pending
        }
        for waiter in enteredWaiters {
            waiter.continuation.resume(returning: true)
        }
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

    func waitUntilEntered(timeout: Duration = .seconds(5)) async -> Bool {
        guard !Task.isCancelled else {
            return false
        }
        let waiterID = UUID()
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            self?.finishEnteredWaiter(id: waiterID, result: false)
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let immediate: Bool? = state.withLock { state in
                    if state.entered {
                        return true
                    }
                    if state.aborted || Task.isCancelled {
                        return false
                    }
                    state.enteredWaiters.append(BoolWaiter(id: waiterID, continuation: continuation))
                    return nil
                }
                if let immediate {
                    continuation.resume(returning: immediate)
                }
            }
        } onCancel: {
            self.finishEnteredWaiter(id: waiterID, result: false)
        }
    }

    func abortWait() {
        let (enteredWaiters, decisionWaiters) = state.withLock { state -> ([BoolWaiter], [BoolWaiter]) in
            state.aborted = true
            let entered = state.enteredWaiters
            let decisions = state.decisionWaiters
            state.enteredWaiters.removeAll()
            state.decisionWaiters.removeAll()
            return (entered, decisions)
        }
        for waiter in enteredWaiters {
            waiter.continuation.resume(returning: false)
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

    private func finishEnteredWaiter(id: UUID, result: Bool) {
        let waiter = state.withLock { state -> BoolWaiter? in
            guard let index = state.enteredWaiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return state.enteredWaiters.remove(at: index)
        }
        waiter?.continuation.resume(returning: result)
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
