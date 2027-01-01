import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("The time of a quick action", .loopbackNetwork, .timeLimit(.minutes(1)))
struct QuickActionTimeTests {
    enum Way {
        case localNetwork
        case tunnel
    }

    private let mac = NoisePrivateKey()
    private let phone = NoisePrivateKey()

    @Test("A silent IP address of a saved name leaves time for the next one [control:quick-two-ips]")
    func silentIPLeavesTime() async {
        let sent = FallbackAttemptRecorder()
        let client = ShortPowerActionClient(
            hostAddressResolver: { _ in ["192.0.2.1", "192.0.2.2"] },
            sendQUIC: { request, host, _ throws(NetworkAdapterError) in
                sent.recordAttempt(host)
                guard host == "192.0.2.2" else {
                    try? await Task.sleep(for: .seconds(request.timeoutSeconds))
                    throw .requestTimedOut
                }
                return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        let outcome = await client.sendPowerAction(
            .lock,
            routes: [.localNetwork(host: "studio.local", port: 51234)],
            hostPublicKey: mac.publicKey,
            timeoutSeconds: 0.5
        )

        #expect(sent.attempted == ["192.0.2.1", "192.0.2.2"])
        guard case .completed = outcome else {
            Issue.record("Expected an answer of the second IP address, got \(outcome)")
            return
        }
    }

    @Test("A request that left the phone keeps its own time for the reply [control:quick-reply-time]")
    func replyHasItsOwnTime() async throws {
        async let localNetwork = lockStatus(afterSlowReplyOver: .localNetwork)
        async let tunnel = lockStatus(afterSlowReplyOver: .tunnel)
        #expect(try await [localNetwork, tunnel] == [.done, .done])
    }

    private func lockStatus(afterSlowReplyOver way: Way) async throws -> PowerActionStatus {
        let arbiter = HostSessionArbiter(
            hostStaticKey: mac,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: phone.publicKey, pairedAtUnixSeconds: 1000)
            ]),
            controlHeartbeatPolicy: .disabled
        )
        await arbiter.setPowerActionHandler { request in
            try? await Task.sleep(for: .milliseconds(900))
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        return try await lock(on: arbiter, over: way).status
    }

    @Test("A quick action starts no address after its total time [control:quick-total-limit]")
    func totalTimeEndsTheSearch() async {
        let limits = Mutex<[TimeInterval]>([])
        let client = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            sendQUIC: { request, _, _ throws(NetworkAdapterError) in
                limits.withLock { $0.append(request.timeoutSeconds) }
                try? await Task.sleep(for: .seconds(request.timeoutSeconds))
                throw .requestTimedOut
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        let outcome = await client.sendPowerAction(
            .lock,
            routes: (1 ... 6).map { .localNetwork(host: "192.0.2.\($0)", port: 51234) },
            hostPublicKey: mac.publicKey,
            timeoutSeconds: 0.1,
            totalSeconds: 0.24
        )

        let used = limits.withLock(\.self)
        #expect(!used.isEmpty && used.count < 6)
        #expect(used.reduce(0, +) <= 0.24)
        #expect(outcome == .unreachable(.timedOut))
    }

    private func lock(on arbiter: HostSessionArbiter, over way: Way) async throws -> PowerActionResult {
        switch way {
        case .localNetwork:
            let server = HostQuicServer(arbiter: arbiter)
            let port = try await server.listen(port: 0)
            defer { Task { await server.stop() } }
            return try await ClientQuicTransport(clientStaticKey: phone).sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: port,
                hostPublicKey: mac.publicKey,
                timeoutSeconds: 0.75,
                replySeconds: 20
            )
        case .tunnel:
            let server = HostDualWebSocketServer(arbiter: arbiter)
            let port = try await server.listen(port: 0)
            defer { Task { await server.stop() } }
            return try await ClientDualWebSocketTransport(clientStaticKey: phone).sendPowerAction(
                .lock,
                endpoint: DualWebSocketEndpoint(loopbackPort: port),
                hostPublicKey: mac.publicKey,
                timeoutSeconds: 0.75,
                replySeconds: 20
            )
        }
    }
}
