import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Host Arbiter Sleep Guard Tests")
struct HostArbiterSleepGuardTests {
    private final class Harness: Sendable {
        let hostKey: NoisePrivateKey
        let clientKey: NoisePrivateKey
        let arbiter: HostSessionArbiter
        let server: HostQuicServer
        let port: UInt16
        let negotiated = Mutex<Set<UUID>>([])

        init(
            hostKey: NoisePrivateKey,
            clientKey: NoisePrivateKey,
            arbiter: HostSessionArbiter,
            server: HostQuicServer,
            port: UInt16
        ) {
            self.hostKey = hostKey
            self.clientKey = clientKey
            self.arbiter = arbiter
            self.server = server
            self.port = port
        }
    }

    @Test("Arbiter sleep guard rejects pre-hello, disarmed, and preempted Sessions atomically")
    func arbiterSleepGuardRejectsPreHelloDisarmedAndPreemptedSessions() async throws {
        let h = try await makeHarness()
        defer { Task { await h.server.stop() } }
        let first = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await h.arbiter.activeSessionID)
        let calls = Mutex(0)
        let runSleep: @Sendable () -> Bool = { calls.withLock { $0 += 1 }
            return true
        }

        #expect(await h.arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { runSleep() }
        ) == .sessionUnavailable)

        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(firstID) } })
        #expect(await h.arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { nil }
        ) == .hostDisarmed)

        let second = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await second.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await second.close() } }
        let secondID = try #require(await h.arbiter.activeSessionID)
        #expect(secondID != firstID)
        try await second.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(secondID) } })
        #expect(await h.arbiter.tryPerformSleepForActiveSession(
            sessionID: firstID, performIfAuthorized: { runSleep() }
        ) == .sessionUnavailable)
        #expect(calls.withLock { $0 } == 0)
        #expect(await h.arbiter.tryPerformSleepForActiveSession(
            sessionID: secondID, performIfAuthorized: { runSleep() }
        ) == .sleepAccepted)
        #expect(calls.withLock { $0 } == 1)
    }

    @Test("Displaced Session sleep waits for reconnect rollback and returns disarmed refusal instead of unavailable")
    func displacedSessionSleepWaitsForReconnectRollbackAndReturnsDisarmedRefusal() async throws {
        let h = try await makeHarness()
        defer { Task { await h.server.stop() } }
        let first = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await h.arbiter.activeSessionID)
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: hello))
        try await awaitNegotiatedSession(in: { h.negotiated.withLock { $0.contains(firstID) } })

        let refusalID = UUID()
        let refusalFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(
                PowerActionResult(requestID: refusalID, action: .sleep, status: .refusedViewOnly)
            ).encode()
        )
        let rollbackSleepTask = Mutex<Task<ActiveSessionSleepOutcome, Never>?>(nil)
        let rollbackSendTask = Mutex<Task<Void, Error>?>(nil)
        await h.arbiter.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            let sleepTask = Task {
                await h.arbiter.tryPerformSleepForActiveSession(sessionID: firstID, performIfAuthorized: { nil })
            }
            let sendTask = Task {
                try await h.arbiter.sendFrameAfterPendingReconnect(refusalFrame, forSession: firstID)
            }
            rollbackSleepTask.withLock { $0 = sleepTask }
            rollbackSendTask.withLock { $0 = sendTask }
            while await h.arbiter.displacementWaiterCount(for: firstID) < 2 {
                await Task.yield()
            }
            throw .connectionClosed
        }

        let second = ClientQuicTransport(clientStaticKey: h.clientKey)
        defer { Task { await second.close() } }
        _ = try? await second.connect(
            host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey, timeoutSeconds: 1.0
        )
        #expect(await h.arbiter.activeSessionID == firstID)
        let sleepTask = try #require(rollbackSleepTask.withLock { $0 })
        let sendTask = try #require(rollbackSendTask.withLock { $0 })
        #expect(await sleepTask.value == .hostDisarmed)
        try await sendTask.value
        let received = try await first.receiveFrame()
        #expect(try ControlMessage.decode(received.payload) == .powerActionResult(
            PowerActionResult(requestID: refusalID, action: .sleep, status: .refusedViewOnly)
        ))
        try await assertCommittedReconnectCancelsDisplacedSleep(harness: h, firstID: firstID)
    }

    private func assertCommittedReconnectCancelsDisplacedSleep(
        harness h: Harness,
        firstID: UUID
    ) async throws {
        let sleepCalls = Mutex(0)
        let commitSleepTask = Mutex<Task<ActiveSessionSleepOutcome, Never>?>(nil)
        await h.arbiter.setReadyDeliverySender { channel, readyBytes throws(NetworkAdapterError) in
            let task = Task {
                await h.arbiter.tryPerformSleepForActiveSession(
                    sessionID: firstID,
                    performIfAuthorized: { sleepCalls.withLock { $0 += 1 }
                        return true
                    }
                )
            }
            commitSleepTask.withLock { $0 = task }
            while await h.arbiter.displacementWaiterCount(for: firstID) < 1 {
                await Task.yield()
            }
            try await channel.sendHandshakeBytes(readyBytes)
        }
        let third = ClientQuicTransport(clientStaticKey: h.clientKey)
        _ = try await third.connect(host: "127.0.0.1", port: h.port, hostPublicKey: h.hostKey.publicKey)
        defer { Task { await third.close() } }
        let task = try #require(commitSleepTask.withLock { $0 })
        #expect(await task.value == .sessionUnavailable)
        #expect(sleepCalls.withLock { $0 } == 0)
    }

    private func makeHarness() async throws -> Harness {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore, defaultInputEnabled: true)
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let harness = Harness(
            hostKey: hostKey,
            clientKey: clientKey,
            arbiter: arbiter,
            server: server,
            port: port
        )
        await arbiter.setFrameHandler { sessionID, action, _ in
            if case .acceptControl(.hello) = action { harness.negotiated.withLock { _ = $0.insert(sessionID) } }
        }
        return harness
    }

    private func awaitNegotiatedSession(in check: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !check(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(check())
    }
}
