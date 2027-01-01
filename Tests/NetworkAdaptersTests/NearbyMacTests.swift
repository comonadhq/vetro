import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

private struct LockableMac {
    let key = NoisePrivateKey()
    let server: HostQuicServer
    let port: UInt16
    private let locks: Locks

    final class Locks: Sendable {
        private let count = Mutex(0)

        var value: Int {
            count.withLock { $0 }
        }

        func add() {
            count.withLock { $0 += 1 }
        }
    }

    var lockCount: Int {
        locks.value
    }

    init(pairedWith phone: NoisePublicKey) async throws {
        let arbiter = HostSessionArbiter(
            hostStaticKey: key,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "iphone", name: "iPhone", publicKey: phone, pairedAtUnixSeconds: 1000)
            ]),
            controlHeartbeatPolicy: .disabled
        )
        let locks = Locks()
        self.locks = locks
        await arbiter.setPowerActionHandler { request in
            locks.add()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        server = HostQuicServer(arbiter: arbiter)
        port = try await server.listen(port: 0)
    }
}

private final class SilentDevice: Sendable {
    let port: UInt16
    private let listener: NWListener

    init() async throws {
        let listener = try NWListener(using: .udp, on: .any)
        listener.newConnectionHandler = { $0.start(queue: .global()) }
        let (states, changes) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { changes.yield($0) }
        listener.start(queue: .global())
        for await state in states {
            if case .ready = state {
                break
            }
        }
        port = try #require(listener.port?.rawValue)
        self.listener = listener
    }

    func stop() {
        listener.cancel()
    }
}

@Suite("A quick action finds the Mac nearby", .loopbackNetwork, .timeLimit(.minutes(1)))
struct NearbyMacTests {
    enum Stranger: CaseIterable {
        case answers
        case staysSilent
    }

    private let phone = NoisePrivateKey()

    @Test("A Mac with a new address locks one time, and no other Mac gets a question [control:quick-nearby-address]")
    func newAddressLocks() async throws {
        let mac = try await LockableMac(pairedWith: phone.publicKey)
        let other = try await LockableMac(pairedWith: phone.publicKey)
        let outcome = await lock(mac, nearby: [
            [],
            [record(of: other, port: other.port)],
            [record(of: other, port: other.port), record(of: mac, port: mac.port)]
        ])

        #expect(outcome.isLocked)
        #expect(mac.lockCount == 1)
        #expect(other.lockCount == 0)
        await mac.server.stop()
        await other.server.stop()
    }

    @Test(
        "A device with the copied record gets no request and does not hide the Mac [control:quick-nearby-stranger]",
        arguments: Stranger.allCases
    )
    func strangerGetsNoRequest(stranger: Stranger) async throws {
        let mac = try await LockableMac(pairedWith: phone.publicKey)
        let copy = try await LockableMac(pairedWith: phone.publicKey)
        let silent = try await SilentDevice()
        let port = stranger == .answers ? copy.port : silent.port
        let copied = record(of: mac, port: port, name: "A Studio Mac")

        let alone = await lock(mac, nearby: [[copied]], timeoutSeconds: 0.3)
        #expect(!alone.isLocked)
        #expect(mac.lockCount == 0)

        let beside = await lock(mac, nearby: [[copied], [copied, record(of: mac, port: mac.port)]])
        #expect(beside.isLocked)
        #expect(mac.lockCount == 1)
        #expect(copy.lockCount == 0)
        silent.stop()
        await mac.server.stop()
        await copy.server.stop()
    }

    @Test("A Mac that answers at two addresses locks one time [control:quick-nearby-once]")
    func twoAnswersLockOneTime() async throws {
        let mac = try await LockableMac(pairedWith: phone.publicKey)
        let outcome = await lock(
            mac,
            saved: [.localNetwork(host: "127.0.0.1", port: mac.port)],
            nearby: [[record(of: mac, port: mac.port), record(of: mac, port: mac.port, name: "Studio Mac (2)")]]
        )

        #expect(outcome.isLocked)
        #expect(mac.lockCount == 1)
        await mac.server.stop()
    }

    @Test("A request with no reply never goes to a second address [control:quick-nearby-no-reply]", arguments: [
        [TransportRoute.localNetwork(host: "192.0.2.1", port: 1)], []
    ])
    func lostReplyEndsTheSearch(saved: [TransportRoute]) async {
        let sent = FallbackAttemptRecorder()
        let key = NoisePrivateKey().publicKey
        let mac = DiscoveredLocalHost(
            serviceName: "Studio Mac",
            domain: "local.",
            hostPublicKeyFingerprint: String(key.hexString.prefix(16)),
            port: 1,
            endpoint: .hostPort(host: "192.0.2.9", port: 1)
        )
        let client = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            nearby: NearbyPowerAction(
                updates: { AsyncStream { $0.yield([mac]) } },
                ask: { _, _ in },
                send: { _, mac throws(NetworkAdapterError) in
                    sent.recordAttempt(mac.serviceName)
                    throw .powerActionReplyUncertain("lost")
                }
            ),
            sendQUIC: { _, host, _ throws(NetworkAdapterError) in
                sent.recordAttempt(host)
                throw .powerActionReplyUncertain("lost")
            },
            sendDualWSS: { _, route, _ throws(NetworkAdapterError) in
                sent.recordAttempt(route.canonicalString)
                throw .connectionClosed
            }
        )
        let remote = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let outcome = await client.sendPowerAction(.lock, routes: saved + [remote], hostPublicKey: key)

        #expect(outcome == .replyUncertain)
        #expect(sent.attempted == [saved.isEmpty ? "Studio Mac" : "192.0.2.1"])
    }

    @Test("Each record of the Mac gets one question, and at most 8 records get one [control:quick-nearby-questions]")
    func questionsHaveALimit() async {
        let asked = FallbackAttemptRecorder()
        let key = NoisePrivateKey().publicKey
        let records = (1 ... 12).map { number in
            DiscoveredLocalHost(
                serviceName: "Mac \(number)",
                domain: "local.",
                hostPublicKeyFingerprint: number == 2 ? "0011223344556677" : String(key.hexString.prefix(16)),
                port: 1,
                endpoint: .hostPort(host: "192.0.2.9", port: 1)
            )
        }
        let macs = NearbyMacs<PowerActionResult>(updates: {
            AsyncStream { search in
                for count in 1 ... records.count {
                    search.yield(Array(records.prefix(count)))
                }
                search.finish()
            }
        }, ask: { _, mac throws(NetworkAdapterError) in
            asked.recordAttempt(mac.serviceName)
            throw .requestTimedOut
        }, send: { _, _ throws(NetworkAdapterError) in throw .connectionClosed })
        let attempt = ShortRequestAttempt(hostPublicKey: key, timeoutSeconds: 20, canSendFrame: { true })

        #expect(await macs.firstAnswer(to: attempt) == nil)
        #expect(asked.attempted.sorted() == [1, 3, 4, 5, 6, 7, 8, 9].map { "Mac \($0)" })
    }

    private func lock(
        _ mac: LockableMac,
        saved: [TransportRoute] = [],
        nearby: [[DiscoveredLocalHost]],
        timeoutSeconds: TimeInterval = 20
    ) async -> ShortPowerActionOutcome {
        await ShortPowerActionClient(
            clientStaticKey: phone,
            hostAddressResolver: { [$0] },
            nearbyMacs: {
                AsyncStream { search in
                    nearby.forEach { search.yield($0) }
                }
            }
        ).sendPowerAction(.lock, routes: saved, hostPublicKey: mac.key.publicKey, timeoutSeconds: timeoutSeconds)
    }

    private func record(of mac: LockableMac, port: UInt16, name: String = "Studio Mac") -> DiscoveredLocalHost {
        DiscoveredLocalHost(
            serviceName: name,
            domain: "local.",
            hostPublicKeyFingerprint: String(mac.key.publicKey.hexString.prefix(16)),
            port: port,
            endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        )
    }
}

private extension ShortPowerActionOutcome {
    var isLocked: Bool {
        if case let .completed(result, _) = self { result.status == .done } else { false }
    }
}
