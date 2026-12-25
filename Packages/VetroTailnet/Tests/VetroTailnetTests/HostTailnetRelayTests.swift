import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
@_spi(Testing) import TailnetLive
import Testing
import TransportCore
@testable import NetworkAdapters

extension LiveTailnetNodeDriverTests {
    struct HostTailnetRelay {}
}

extension LiveTailnetNodeDriverTests.HostTailnetRelay {
    private static let relayedFrameCount: UInt64 = 512
    private static let relayedFrameWindow: UInt64 = 128

    @Test("The Client pairs through the Host relay and sends 512 QUIC frames with 0 lost as a tailnet peer")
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
            let tailnet = HostTailnet(
                driver: pair.host,
                configuration: pair.hostConfiguration,
                renewStateKey: freshStateKey
            )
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

    @Test("A Client that the signer policy denies gets the denial before Noise, and then its relay flow closes")
    func deniedClientGetsTheDenialAndItsRelayFlowCloses() async throws {
        try await withTailnetPair { pair in
            let hostKey = NoisePrivateKey()
            let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: InMemoryPeerStore())
            let flows = FlowRecordingDriver(pair.host)
            let tailnet = HostTailnet(
                driver: flows,
                configuration: pair.hostConfiguration,
                renewStateKey: freshStateKey
            )
            let relayServer = HostQuicServer(arbiter: arbiter, tailnetRelay: tailnet)
            let client = ClientQuicTransport()
            var failure: (any Error)?
            do {
                try await tailnet.serve(quicLoopbackPort: relayServer.listen(), arbiter: arbiter)
                let pathPort = try await pair.client.openPacketPath(to: pair.hostSelf.stableNodeID)
                let ticket = await arbiter.beginPairing(mode: .qrCode)

                await #expect(throws: deniedBeforeNoise) {
                    try await client.pair(
                        host: "127.0.0.1",
                        port: pathPort,
                        hostPublicKey: hostKey.publicKey,
                        preSharedKey: ticket.preSharedKey
                    )
                }
                let deniedFlowPorts = flows.classifiedPorts
                #expect(deniedFlowPorts.isEmpty == false)
                #expect(try await Self.eventually {
                    deniedFlowPorts.allSatisfy { pair.host.tailnetSource(ofLoopbackPort: $0) == nil }
                })
            } catch {
                failure = error
            }
            await client.close()
            await tailnet.stopServing()
            await relayServer.stop()
            if let failure {
                throw failure
            }
        }
    }

    private static func eventually(_ condition: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline, !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        return condition()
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

private let deniedBeforeNoise = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")

private final class FlowRecordingDriver: TailnetNodeDriver {
    private let base: LiveTailnetNodeDriver
    private let classified = Mutex<Set<UInt16>>([])

    init(_ base: LiveTailnetNodeDriver) {
        self.base = base
    }

    var classifiedPorts: Set<UInt16> {
        classified.withLock { $0 }
    }

    func tailnetSource(ofLoopbackPort port: UInt16) -> TailnetEndpoint? {
        let source = base.tailnetSource(ofLoopbackPort: port)
        if source != nil {
            classified.withLock { _ = $0.insert(port) }
        }
        return source
    }

    func start(_ configuration: TailnetNodeConfiguration) async throws(TailnetDriverError) {
        try await base.start(configuration)
    }

    func status() async throws(TailnetDriverError) -> TailnetNodeStatus {
        try await base.status()
    }

    func beginInteractiveLogin() async throws(TailnetDriverError) {
        try await base.beginInteractiveLogin()
    }

    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        try await base.whois(remoteAddress: remoteAddress)
    }

    func ping(_ node: TailnetStableNodeID) async throws(TailnetDriverError) -> TailnetPingResult {
        try await base.ping(node)
    }

    func logout() async throws(TailnetDriverError) {
        try await base.logout()
    }

    func stop() async {
        await base.stop()
    }

    func startRelay(tailnetPort: UInt16, loopbackPort: UInt16) async throws(TailnetDriverError) {
        try await base.startRelay(tailnetPort: tailnetPort, loopbackPort: loopbackPort)
    }

    func closeFlow(loopbackPort: UInt16, peer: TailnetEndpoint) async {
        await base.closeFlow(loopbackPort: loopbackPort, peer: peer)
    }

    func openPacketPath(to node: TailnetStableNodeID) async throws(TailnetDriverError) -> UInt16 {
        try await base.openPacketPath(to: node)
    }

    func closePacketPath(port: UInt16) async {
        await base.closePacketPath(port: port)
    }

    func closeRelays() async {
        await base.closeRelays()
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
