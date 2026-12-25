import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Heartbeat answers of the Host", .timeLimit(.minutes(1)))
struct HeartbeatAnswerTests {
    @Test("A device that reads nothing makes only one heartbeat answer wait [control:heartbeat-answer-limit]")
    func onlyTheNewestAnswerWaits() async throws {
        try await withSession { arbiter, client, sessionID in
            let isWriting = Mutex(false)
            let isReleased = Mutex(false)
            await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
                isWriting.withLock { $0 = true }
                while !isReleased.withLock({ $0 }), !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                try await proceed()
            }
            await ask(1, on: arbiter, sessionID: sessionID)
            while !isWriting.withLock({ $0 }) {
                try await Task.sleep(for: .milliseconds(5))
            }

            for number in 2 ... 1000 {
                await ask(UInt64(number), on: arbiter, sessionID: sessionID)
            }

            #expect(await arbiter.queuedControlSendCount(for: sessionID) == 1)
            isReleased.withLock { $0 = true }
            let first = try await answer(to: client)
            let second = try await answer(to: client)
            #expect([first, second] == [1, 1000])
        }
    }

    @Test("A device that reads gets each heartbeat answer [control:heartbeat-answer-each]")
    func eachQuestionGetsItsAnswer() async throws {
        try await withSession { arbiter, client, sessionID in
            for number in UInt64(1) ... 5 {
                await ask(number, on: arbiter, sessionID: sessionID)
                let answered = try await answer(to: client)
                #expect(answered == number)
            }
        }
    }

    private func ask(_ number: UInt64, on arbiter: HostSessionArbiter, sessionID: UUID) async {
        let question = ControlMessage.ping(timestampMs: ControlHeartbeat.correlationBit | number)
        guard let payload = try? question.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            Issue.record("The question has no bytes.")
            return
        }
        #expect(await arbiter.interceptControlHeartbeatIfNeeded(frame, sessionID: sessionID))
    }

    private func answer(to client: ClientQuicTransport) async throws -> UInt64? {
        guard case let .pong(tag) = try await ControlMessage.decode(client.receiveFrame().payload) else {
            return nil
        }
        return tag & ~ControlHeartbeat.correlationBit
    }

    private func withSession(
        _ body: (HostSessionArbiter, ClientQuicTransport, UUID) async throws -> Void
    ) async throws {
        let (hostKey, clientKey) = (NoisePrivateKey(), NoisePrivateKey())
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "phone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
            ]),
            defaultInputEnabled: true
        )
        let server = HostQuicServer(arbiter: arbiter)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let port = try await server.listen(port: 0)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let sessionID = try #require(await arbiter.activeSessionID)
        do {
            try await body(arbiter, client, sessionID)
        } catch {
            Issue.record(error)
        }
        await client.close()
        await server.stop()
    }
}
