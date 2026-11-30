import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Testing
@testable import NetworkAdapters

private actor ListenStartGate {
    private var boundPort: UInt16?
    private var readyWaiter: CheckedContinuation<UInt16, Never>?
    private var released = false
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pauseAfterReady(port: UInt16) async {
        boundPort = port
        if let waiter = readyWaiter {
            readyWaiter = nil
            waiter.resume(returning: port)
        }
        guard !released else {
            return
        }
        await withCheckedContinuation { continuation in
            releaseWaiter = continuation
        }
    }

    func waitForCandidatePort() async -> UInt16 {
        if let boundPort {
            return boundPort
        }
        return await withCheckedContinuation { continuation in
            readyWaiter = continuation
        }
    }

    func release() {
        released = true
        if let waiter = releaseWaiter {
            releaseWaiter = nil
            waiter.resume()
        }
    }
}

@Suite("HostQuicServer Listener Rebind and Epoch Isolation Suite")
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

    @Test("Uncommitted starting listener cannot authenticate or change active session when a newer listen commits")
    func uncommittedStartingListenerCannotInstallSessionBeforeCommit() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let gate = ListenStartGate()

        let olderListenTask = Task {
            try await server.listen(port: 0) { nwListener, queue throws(NetworkAdapterError) in
                let port = try await startListenerAndAwaitPort(nwListener, queue: queue)
                await gate.pauseAfterReady(port: port)
                return port
            }
        }

        let candidatePort = await gate.waitForCandidatePort()
        let candidateClient = ClientQuicTransport(clientStaticKey: clientKey)
        let connectTask = Task {
            try await candidateClient.connect(
                host: "127.0.0.1",
                port: candidatePort,
                hostPublicKey: hostKey.publicKey
            )
        }

        while await server.pendingStartConnectionCount == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await server.activePeerPublicKey == nil)

        let committedPort = try await server.listen(port: 0)
        await gate.release()

        let olderListenResult = await olderListenTask.result
        if case .success = olderListenResult {
            Issue.record("Older listen must fail after newer listen commits a newer epoch")
        }
        let connectResult = await connectTask.result
        if case .success = connectResult {
            Issue.record("Client on uncommitted superseded listener must not authenticate")
        }
        #expect(await server.activePeerPublicKey == nil)
        #expect(await server.boundPort == committedPort)

        await candidateClient.close()

        let committedClient = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await committedClient.connect(
            host: "127.0.0.1",
            port: committedPort,
            hostPublicKey: hostKey.publicKey
        )
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        await committedClient.close()
        await server.stop()
    }

    @Test("Early connection accepted during listen startup authenticates after that listener commits")
    func earlyConnectionOnWinningStartingListenerAuthenticatesAfterCommit() async throws {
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

        let candidatePort = await gate.waitForCandidatePort()
        let earlyClient = ClientQuicTransport(clientStaticKey: clientKey)
        let connectTask = Task {
            try await earlyClient.connect(
                host: "127.0.0.1",
                port: candidatePort,
                hostPublicKey: hostKey.publicKey
            )
        }

        while await server.pendingStartConnectionCount == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await server.activePeerPublicKey == nil)

        await gate.release()
        let boundPort = try await listenTask.value
        #expect(boundPort == candidatePort)

        _ = try await connectTask.value
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        await earlyClient.close()
        await server.stop()
    }
}
