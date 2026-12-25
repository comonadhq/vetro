import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
@testable import NetworkAdapters

private actor ListenStartGate {
    private var boundPort: UInt16?
    private var released = false
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pauseAfterReady(port: UInt16) async {
        boundPort = port
        guard !released else {
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if released || Task.isCancelled {
                    continuation.resume()
                } else {
                    releaseWaiter = continuation
                }
            }
        } onCancel: {
            Task { await self.release() }
        }
    }

    func waitForCandidatePort(timeout: Duration = .seconds(5)) async -> UInt16? {
        let deadline = ContinuousClock.now + timeout
        while boundPort == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return boundPort
    }

    func release() {
        released = true
        if let waiter = releaseWaiter {
            releaseWaiter = nil
            waiter.resume()
        }
    }
}

private struct GatedListenHarness {
    let hostKey: NoisePrivateKey
    let clientKey: NoisePrivateKey
    let server: HostQuicServer
    let gate: ListenStartGate
    let client: ClientQuicTransport
    let candidatePort: UInt16
    let listenTask: Task<UInt16, any Error>
    let connectTask: Task<String, any Error>

    static func start() async -> Self {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let gate = ListenStartGate()
        let listenTask = Task {
            try await server.listen(port: 0) { nwListener, queue throws(NetworkAdapterError) in
                let port = try await startListenerAndAwaitPort(nwListener, queue: queue)
                await gate.pauseAfterReady(port: port)
                return port
            }
        }
        let candidatePort = await gate.waitForCandidatePort() ?? 0
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let connectTask = Task {
            try await client.connect(
                host: "127.0.0.1",
                port: candidatePort,
                hostPublicKey: hostKey.publicKey
            )
        }
        return Self(
            hostKey: hostKey,
            clientKey: clientKey,
            server: server,
            gate: gate,
            client: client,
            candidatePort: candidatePort,
            listenTask: listenTask,
            connectTask: connectTask
        )
    }

    func waitForBufferedConnection(timeout: Duration = .seconds(2)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await server.pendingStartConnectionCount > 0 {
                return true
            }
            if await server.activePeerPublicKey != nil {
                return false
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await server.pendingStartConnectionCount > 0
    }

    func cleanup() async {
        await gate.release()
        connectTask.cancel()
        await client.close()
        await server.stop()
        _ = await listenTask.result
        _ = await connectTask.result
    }
}

private protocol HostServer: Sendable {
    func listen(port: UInt16, startListener: ListenerStart) async throws(NetworkAdapterError) -> UInt16
    func stop() async
}

extension HostQuicServer: HostServer {}
extension HostDualWebSocketServer: HostServer {}

enum HostServerKind: CaseIterable, Sendable {
    case direct
    case tunnel

    fileprivate func makeServer() -> any HostServer {
        let arbiter = HostSessionArbiter(hostStaticKey: NoisePrivateKey(), peerStore: InMemoryPeerStore())
        return switch self {
        case .direct: HostQuicServer(arbiter: arbiter)
        case .tunnel: HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        }
    }
}

@Suite("HostQuicServer Listener Rebind and Epoch Isolation Suite", .loopbackNetwork, .timeLimit(.minutes(1)))
struct HostListenerLifecycleTests {
    @Test("Calling listen with the currently bound port succeeds without Address already in use")
    func listenWithCurrentBoundPortSucceedsWithoutConflict() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(hostName: "Vetro Studio", enableBonjour: true)
        )
        let boundPort = try await server.listen(port: 0)
        let reboundPort = try await server.listen(port: boundPort)
        #expect(reboundPort == boundPort)
        #expect(await server.boundPort == boundPort)

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: boundPort, hostPublicKey: hostKey.publicKey)
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        await client.close()
        await server.stop()
    }

    @Test("Each stop returns only when its port is free [control:host-port-free]", arguments: HostServerKind.allCases)
    func stopFreesThePort(kind: HostServerKind) async throws {
        var port: UInt16 = 0
        for _ in 0 ..< 100 {
            let server = kind.makeServer()
            await server.stop()
            let used = Mutex<NWListener?>(nil)
            port = try await server.listen(port: port) { listener, queue throws(NetworkAdapterError) in
                used.withLock { $0 = listener }
                return try await startListenerAndAwaitPort(listener, queue: queue)
            }
            let otherStop = Task { await server.stop() }
            await Task.yield()
            await server.stop()
            try #require(used.withLock { $0?.state } == .cancelled)
            withExtendedLifetime(otherStop) {}
        }
    }

    @Test("A stop during a start frees the port [control:host-port-start]", arguments: HostServerKind.allCases)
    func stopDuringAStartFreesThePort(kind: HostServerKind) async throws {
        let server = kind.makeServer()
        let gate = ListenStartGate()
        let start = Task {
            try await server.listen(port: 0) { listener, queue throws(NetworkAdapterError) in
                let port = try await startListenerAndAwaitPort(listener, queue: queue)
                await gate.pauseAfterReady(port: port)
                return port
            }
        }
        let port = try #require(await gate.waitForCandidatePort())

        await server.stop()
        let next = kind.makeServer()
        #expect(try await next.listen(port: port, startListener: startListenerAndAwaitPort) == port)
        await gate.release()

        await #expect(throws: NetworkAdapterError.connectionClosed) { try await start.value }
        await next.stop()
        await server.stop()
    }

    @Test("A listener that never reports its end holds a stop only for the limit [control:host-port-limit]")
    func listenerWithNoEndHoldsNothing() async throws {
        let listener = try makeHostNWListener(port: 0)
        listener.stateUpdateHandler = { _ in }
        let begin = ContinuousClock.now

        await cancelListener(listener, limitSeconds: 0.05).value

        let wait = ContinuousClock.now - begin
        #expect(wait >= .milliseconds(50))
        #expect(wait < .seconds(20))
        #expect(listener.state == .setup)
    }

    @Test("A start never hangs when a stop comes at the same time [control:host-port-race]")
    func startNeverHangs() async {
        let begin = ContinuousClock.now
        for round in 0 ..< 300 {
            let server = HostServerKind.allCases[round % 2].makeServer()
            let start = Task { try await server.listen(port: 0, startListener: startListenerAndAwaitPort) }
            for _ in 0 ..< round % 5 {
                await Task.yield()
            }
            await server.stop()
            _ = await start.result
            await server.stop()
        }
        #expect(ContinuousClock.now - begin < .seconds(10))
    }

    @Test("A wait for the ports ends only after each listener ended [control:host-port-each]")
    func waitCoversEachListener() async throws {
        let (slow, fast) = try (makeHostNWListener(port: 0), makeHostNWListener(port: 0))
        let slowQueue = DispatchQueue(label: "slow listener")
        for (listener, queue) in [(slow, slowQueue), (fast, DispatchQueue(label: "fast listener"))] {
            listener.newConnectionHandler = { $0.cancel() }
            _ = try await startListenerAndAwaitPort(listener, queue: queue)
        }
        var releases = ListenerReleases()
        slowQueue.suspend()
        releases.cancel(slow)
        releases.cancel(fast)
        let wait = Task { [releases] in
            await releases.waitUntilPortsAreFree()
            return slow.state
        }

        try? await Task.sleep(for: .milliseconds(50))
        slowQueue.resume()

        #expect(await wait.value == .cancelled)
    }

    @Test("A cancelled task starts no listener and does not hang [control:host-port-cancelled-start]")
    func cancelledTaskStartsNoListener() async throws {
        let listener = try makeHostNWListener(port: 0)
        listener.newConnectionHandler = { $0.cancel() }
        let start = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await startListenerAndAwaitPort(listener, queue: DispatchQueue(label: "cancelled start"))
        }

        await #expect(throws: NetworkAdapterError.listenerFailed("listener cancelled")) { try await start.value }
        #expect(listener.state == .setup)
    }

    @Test("Uncommitted starting listener cannot authenticate or change active session when a newer listen commits")
    func uncommittedStartingListenerCannotInstallSessionBeforeCommit() async throws {
        let harness = await GatedListenHarness.start()
        guard await harness.waitForBufferedConnection() else {
            Issue.record("Expected starting listener to buffer incoming connection before commit")
            await harness.cleanup()
            return
        }
        #expect(await harness.server.activePeerPublicKey == nil)

        let committedPort: UInt16
        do {
            committedPort = try await harness.server.listen(port: 0)
        } catch {
            await harness.cleanup()
            throw error
        }
        await harness.gate.release()

        if case .success = await harness.listenTask.result {
            Issue.record("Older listen must fail after newer listen commits a newer epoch")
        }
        if case .success = await harness.connectTask.result {
            Issue.record("Client on uncommitted superseded listener must not authenticate")
        }
        #expect(await harness.server.activePeerPublicKey == nil)
        #expect(await harness.server.boundPort == committedPort)
        await harness.client.close()

        let committedClient = ClientQuicTransport(clientStaticKey: harness.clientKey)
        _ = try await committedClient.connect(
            host: "127.0.0.1",
            port: committedPort,
            hostPublicKey: harness.hostKey.publicKey
        )
        #expect(await harness.server.activePeerPublicKey == harness.clientKey.publicKey)

        await committedClient.close()
        await harness.server.stop()
    }

    @Test("Early connection accepted during listen startup authenticates after that listener commits")
    func earlyConnectionOnWinningStartingListenerAuthenticatesAfterCommit() async throws {
        let harness = await GatedListenHarness.start()
        guard await harness.waitForBufferedConnection() else {
            Issue.record("Expected starting listener to buffer incoming connection before commit")
            await harness.cleanup()
            return
        }
        #expect(await harness.server.activePeerPublicKey == nil)

        await harness.gate.release()
        let boundPort = try await harness.listenTask.value
        #expect(boundPort == harness.candidatePort)

        _ = try await harness.connectTask.value
        #expect(await harness.server.activePeerPublicKey == harness.clientKey.publicKey)

        await harness.cleanup()
    }
}
