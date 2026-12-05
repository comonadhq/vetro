import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
@_spi(Testing) import TailnetLive
import Testing
import TransportCore
@testable import NetworkAdapters

extension LiveTailnetNodeDriverTests {
    private static let relayedFrameCount: UInt64 = 10000
    private static let relayedFrameWindow: UInt64 = 128

    @Test("The Client pairs through the Host relay and sends 10,000 QUIC frames with 0 lost as a tailnet peer")
    func clientFramesCrossTheHostRelayWithNoLoss() async throws {
        try await withTailnetPair { pair in
            let clientLogin = "user-2@\(TestControl.tailnetName)"
            let hostKey = NoisePrivateKey()
            let arbiter = HostSessionArbiter(
                hostStaticKey: hostKey,
                peerStore: InMemoryPeerStore(),
                tailscalePeerPolicy: .allowedLogins([clientLogin])
            )
            let received = ReceivedPings()
            await arbiter.setFrameHandler { _, action, _ in
                if case let .acceptControl(.ping(sequence)) = action {
                    received.append(sequence)
                }
            }
            let lanServer = HostQuicServer(arbiter: arbiter)
            let tailnet = HostTailnet(driver: pair.host, configuration: pair.hostConfiguration)
            let relayServer = HostQuicServer(arbiter: arbiter, tailnetRelay: tailnet)
            let client = ClientQuicTransport()
            var failure: (any Error)?
            do {
                _ = try await lanServer.listen()
                try await tailnet.serve(quicLoopbackPort: relayServer.listen(), arbiter: arbiter)
                let pathPort = try await pair.client.openPacketPath(to: pair.hostSelf.stableNodeID)
                let ticket = await arbiter.beginPairing(mode: .qrCode)
                _ = try await client.pair(
                    host: "127.0.0.1",
                    port: pathPort,
                    hostPublicKey: hostKey.publicKey,
                    preSharedKey: ticket.preSharedKey,
                    clientName: "iPhone 17 Pro"
                )
                try await sendPings(through: client, receivedBy: received)

                #expect(received.all == Array(1 ... Self.relayedFrameCount))
                #expect(await arbiter.activeTransportKind == .tailscaleDirect)
                #expect(await arbiter.activeConnection?.tailscalePeerIdentity == TailscalePeerIdentity(
                    nodeID: "TESTCTRL00000002",
                    loginName: clientLogin,
                    isOnline: true
                ))
            } catch {
                failure = error
            }
            await client.close()
            await tailnet.stopServing()
            await relayServer.stop()
            await lanServer.stop()
            if let failure {
                throw failure
            }
        }
    }

    private func sendPings(through client: ClientQuicTransport, receivedBy received: ReceivedPings) async throws {
        var windowStart: UInt64 = 1
        while windowStart <= Self.relayedFrameCount {
            let windowEnd = min(windowStart + Self.relayedFrameWindow - 1, Self.relayedFrameCount)
            for sequence in windowStart ... windowEnd {
                let payload = try ControlMessage.ping(timestampMs: sequence).encode()
                try await client.sendFrame(WireFrame(channel: .control, payload: payload))
            }
            try await received.awaitCount(windowEnd)
            windowStart = windowEnd + 1
        }
    }
}

private final class ReceivedPings: Sendable {
    private let sequences = Mutex<[UInt64]>([])

    var all: [UInt64] {
        sequences.withLock { $0 }
    }

    func append(_ sequence: UInt64) {
        sequences.withLock { $0.append(sequence) }
    }

    func awaitCount(_ count: UInt64) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while sequences.withLock({ UInt64($0.count) }) < count {
            guard ContinuousClock.now < deadline else {
                throw TestControlFailure(description: "the Host received \(all.count) of \(count) frames")
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }
}
