import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("A phone that disappears while it holds an input", .loopbackNetwork, .timeLimit(.minutes(1)))
struct SilentPhoneTests {
    @Test(
        "A relay that goes silent during a hold tells the Mac in time, and the Session stays [control:hold-silent]",
        arguments: [PeerTransportKind.localNetwork, .tailscaleDirect]
    )
    func silentRelayEndsTheHold(kind: PeerTransportKind) async throws {
        let rig = try await Rig(kind: kind)
        #expect(rig.log.all.kinds == [kind])
        for beat in 0 ..< 16 {
            rig.clock.advance(by: Rig.limit / 8)
            try await rig.send(beat.isMultiple(of: 2) ? .device(.holding(true)) : .ping(timestampMs: 1))
            try await rig.waitUntilTheMacHeardIt()
        }
        #expect(rig.log.all.silences.isEmpty)

        let lastSign = rig.clock.now
        rig.relay.goSilent()
        for _ in 0 ..< 3 where rig.log.all.silences.isEmpty {
            try await rig.passOneWait()
        }
        #expect(rig.log.all.silences == [rig.sessionID])
        #expect((Rig.limit ... Rig.limit * 5 / 4).contains(lastSign.duration(to: rig.clock.now)))
        try await rig.passOneWait()
        #expect(rig.log.all.silences == [rig.sessionID, rig.sessionID])
        #expect(await rig.arbiter.sessionPhase(for: rig.sessionID) != nil)
        #expect(rig.log.all.ends == 0)
        await rig.stop()
        #expect(await rig.arbiter.holdWatches.isEmpty)
    }

    @Test("With no hold, silence is no event [control:hold-ended]", arguments: [true, false])
    func silenceWithoutAHoldIsNoEvent(hadHold: Bool) async throws {
        let rig = try await Rig(kind: .localNetwork)
        for isHolding in hadHold ? [true, false] : [] {
            try await rig.send(.device(.holding(isHolding)))
        }
        try await rig.send(.ping(timestampMs: 9))
        try await waitForNetworkTestCondition(label: "the ping") { rig.log.all.pings == 1 }
        #expect(await rig.arbiter.holdWatches.isEmpty)
        rig.relay.goSilent()
        #expect(rig.clock.pendingSleepCount == 0)
        rig.clock.advance(by: Rig.limit * 2)
        #expect(rig.log.all.silences.isEmpty)
        await rig.stop()
    }
}

private final class Rig: Sendable {
    static let limit = Duration.milliseconds(800)

    let clock = ManualTestClock()
    let relay = SilentRelay()
    let arbiter: HostSessionArbiter
    let server: HostQuicServer
    let client: ClientQuicTransport
    let sessionID: UUID
    let log: EventLog

    init(kind: PeerTransportKind) async throws {
        let (hostKey, clientKey) = (NoisePrivateKey(), NoisePrivateKey())
        let peer = PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        let peerStore = InMemoryPeerStore(initialPeers: [peer])
        if kind == .tailscaleDirect {
            let address = "100.80.12.10"
            let owner = TailscalePeerIdentity(nodeID: "n-1", loginName: "alex@example.com", isOnline: true)
            let host = makeTailnetRelayHost(
                hostKey: hostKey,
                peerStore: peerStore,
                verifier: StubTailnetPeerVerifier(whoisByAddress: [address: .success(owner)]),
                peerAddress: address
            )
            (arbiter, server) = (host.arbiter, host.server)
        } else {
            arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
            server = HostQuicServer(arbiter: arbiter)
        }
        let log = EventLog()
        await arbiter.setSilenceLimit(Self.limit)
        await arbiter.wait(on: makeWaitClock(clock: clock, origin: .now))
        await arbiter.setSessionEventHandler { log.note($0) }
        await arbiter.setFrameHandler { _, action, _ in log.note(action) }
        let port = try await relay.start(to: server.listen())
        client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        _ = try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        sessionID = try #require(await arbiter.waitForActiveSessionID())
        self.log = log
    }

    func send(_ message: ControlMessage) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func waitUntilTheMacHeardIt() async throws {
        try await waitForNetworkTestCondition(label: "the Mac heard the sign") {
            await arbiter.heardTheHold(of: sessionID)
        }
    }

    func passOneWait() async throws {
        try await clock.waitUntilPendingSleepCount(atLeast: 1)
        clock.advanceToNextDeadline()
        try await clock.waitUntilPendingSleepCount(atLeast: 1)
    }

    func stop() async {
        await client.close()
        await server.stop()
        await arbiter.stopAll()
        relay.stop()
    }
}

private final class EventLog: Sendable {
    struct Events {
        var kinds: [PeerTransportKind] = []
        var silences: [UUID] = []
        var ends = 0
        var pings = 0
    }

    private let events = Mutex(Events())

    var all: Events {
        events.withLock { $0 }
    }

    func note(_ event: HostSessionEvent) {
        events.withLock { events in
            switch event {
            case let .connected(session): events.kinds.append(session.transportKind)
            case let .phoneWentSilent(sessionID): events.silences.append(sessionID)
            case .disconnected: events.ends += 1
            case .pairingStarted, .pairingFailed: break
            }
        }
    }

    func note(_ action: SessionAction) {
        if case .acceptControl(.ping) = action {
            events.withLock { $0.pings += 1 }
        }
    }
}

private extension HostSessionArbiter {
    func setSilenceLimit(_ limit: Duration) {
        silenceLimit = limit
    }

    func heardTheHold(of sessionID: UUID) -> Bool {
        holdWatches[sessionID]?.lastHeard == waitClock.now()
    }
}
