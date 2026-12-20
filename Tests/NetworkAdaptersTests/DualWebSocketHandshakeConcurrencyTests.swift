import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite(
    "Dual-WSS Concurrent Handshake and Provisional SAS Teardown",
    .loopbackNetwork,
    .serialized,
    .timeLimit(.minutes(1))
)
struct DualWebSocketHandshakeConcurrencyTests {
    @Test("Concurrent connects waiting on pending teardown only let the latest dial open a control socket")
    func concurrentConnectsWaitingOnTeardownOnlyOpenLatestControlSocket() async throws {
        let fixture = try await startServerFixture()
        defer { Task { await fixture.server.stop() } }

        let hookGate = ConcurrentHandshakeGate()
        let hookCalls = Mutex(0)
        let client = ClientDualWebSocketTransport(
            clientStaticKey: fixture.clientKey,
            heartbeatPolicy: .disabled
        )
        defer { Task { await client.close() } }
        await client.setBeforeMediaOpenHookForTesting {
            let call = hookCalls.withLock { current -> Int in
                current += 1
                return current
            }
            if call == 1 {
                await hookGate.enterAndWait()
            }
        }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: fixture.port)
        let dial0 = Task {
            await Self.runConnect(client: client, endpoint: endpoint, hostPublicKey: fixture.hostKey.publicKey)
        }
        await hookGate.waitUntilEntered()

        let dial1 = Task {
            await Self.runConnect(client: client, endpoint: endpoint, hostPublicKey: fixture.hostKey.publicKey)
        }
        let firstWaiting = await waitUntil(timeout: .seconds(2)) {
            await client.pendingCleanupWaiterCountForTesting == 1
        }
        #expect(firstWaiting)
        let dial2 = Task {
            await Self.runConnect(client: client, endpoint: endpoint, hostPublicKey: fixture.hostKey.publicKey)
        }
        let bothWaiting = await waitUntil(timeout: .seconds(2)) {
            await client.pendingCleanupWaiterCountForTesting == 2
        }
        #expect(bothWaiting)

        await hookGate.release()
        let result0 = await dial0.value
        let result1 = await dial1.value
        let result2 = await dial2.value

        guard case .failure = result0 else {
            Issue.record("Expected initial dial to fail when superseded")
            return
        }
        guard case .failure(.connectionClosed) = result1 else {
            Issue.record("Expected superseded dial1 to fail with .connectionClosed, got \(result1)")
            return
        }
        guard case .success = result2 else {
            Issue.record("Expected latest dial2 to succeed, got \(result2)")
            return
        }
        #expect(await client.openedControlSocketCountForTesting == 2)
        #expect(await fixture.arbiter.waitForActiveSessionID() != nil)
    }

    @Test("Calling close from onProvisionalSAS does not deadlock pairing and blocks media open")
    func closingFromProvisionalSASCallbackDoesNotDeadlockPairing() async throws {
        let fixture = try await startServerFixture(pairClient: false)
        defer { Task { await fixture.server.stop() } }

        let client = ClientDualWebSocketTransport(
            clientStaticKey: fixture.clientKey,
            heartbeatPolicy: .disabled
        )
        defer { Task { await client.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: fixture.port)
        let ticket = await fixture.arbiter.beginPairing(mode: .qrCode)

        let pairCompleted = Mutex(false)
        let pairTask = Task<Result<DualWebSocketHandshakeResult, NetworkAdapterError>, Never> {
            do throws(NetworkAdapterError) {
                let result = try await client.pair(
                    endpoint: endpoint,
                    hostPublicKey: fixture.hostKey.publicKey,
                    ticketID: ticket.ticketID,
                    preSharedKey: ticket.preSharedKey,
                    clientName: "iPhone",
                    onProvisionalSAS: { _ in
                        await client.close()
                    }
                )
                pairCompleted.withLock { $0 = true }
                return .success(result)
            } catch {
                pairCompleted.withLock { $0 = true }
                return .failure(error)
            }
        }

        let finished = await waitUntil(timeout: .seconds(2)) {
            pairCompleted.withLock { $0 }
        }
        #expect(finished)
        guard finished else {
            pairTask.cancel()
            return
        }
        let result = await pairTask.value
        guard case .failure(.connectionClosed) = result else {
            Issue.record("Expected .connectionClosed after closing in onProvisionalSAS, got \(result)")
            return
        }
        #expect(await client.openedMediaSocketCountForTesting == 0)
        #expect(await client.hasOpenLanes == false)
        #expect(await fixture.arbiter.activeSessionID == nil)
    }

    private struct ServerFixture {
        let hostKey: NoisePrivateKey
        let clientKey: NoisePrivateKey
        let arbiter: HostSessionArbiter
        let server: HostDualWebSocketServer
        let port: UInt16
    }

    private func startServerFixture(pairClient: Bool = true) async throws -> ServerFixture {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        if pairClient {
            try await peerStore.savePeer(
                PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
            )
        }
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            controlHeartbeatPolicy: .disabled
        )
        let server = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .namedTunnel(accessValidator: nil)
        )
        let port = try await server.listen(port: 0)
        return ServerFixture(hostKey: hostKey, clientKey: clientKey, arbiter: arbiter, server: server, port: port)
    }

    private static func runConnect(
        client: ClientDualWebSocketTransport,
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey
    ) async -> Result<DualWebSocketHandshakeResult, NetworkAdapterError> {
        do throws(NetworkAdapterError) {
            return try await .success(client.connect(endpoint: endpoint, hostPublicKey: hostPublicKey))
        } catch {
            return .failure(error)
        }
    }

    private func waitUntil(
        timeout: Duration,
        interval: Duration = .milliseconds(5),
        condition: () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: interval)
        }
        return await condition()
    }
}

private actor ConcurrentHandshakeGate {
    private var entered = false
    private var released = false
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        entered = true
        for waiter in enteredWaiters {
            waiter.resume()
        }
        enteredWaiters.removeAll()
        guard !released else {
            return
        }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                releaseWaiters.append(continuation)
            }
        }
    }

    func waitUntilEntered() async {
        if entered {
            return
        }
        await withCheckedContinuation { continuation in
            if entered {
                continuation.resume()
            } else {
                enteredWaiters.append(continuation)
            }
        }
    }

    func release() {
        released = true
        for waiter in releaseWaiters {
            waiter.resume()
        }
        releaseWaiters.removeAll()
    }
}
