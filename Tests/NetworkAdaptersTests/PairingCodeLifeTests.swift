import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Life of a pairing code")
struct PairingCodeLifeTests {
    struct ClockStep: Sendable {
        let wallSeconds: Int64
        let monotonicSeconds: Int64
        let isValid: Bool
    }

    @Test(
        "A pairing code lives 120 seconds on both clocks [control:pairing-code-both-clocks]",
        arguments: [
            ClockStep(wallSeconds: -3600, monotonicSeconds: 120, isValid: false),
            ClockStep(wallSeconds: 120, monotonicSeconds: 1, isValid: false),
            ClockStep(wallSeconds: -3600, monotonicSeconds: 119, isValid: true),
            ClockStep(wallSeconds: 119, monotonicSeconds: 119, isValid: true)
        ]
    )
    func codeLivesTheSameTimeOnBothClocks(_ step: ClockStep) async throws {
        let uptime = Mutex(ContinuousClock.now)
        let registry = PairingRegistry(monotonicNow: { uptime.withLock { $0 } })
        let used = await registry.issueTicket(mode: .qrCode, nowUnixSeconds: 10000)
        uptime.withLock { $0 += .seconds(step.monotonicSeconds) }
        let now = 10000 + step.wallSeconds

        #expect((registry.secondsLeft(of: used, nowUnixSeconds: now) > 0) == step.isValid)
        if step.isValid {
            #expect(try await registry.consume(ticketID: used.ticketID, nowUnixSeconds: now) == used)
        } else {
            await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
                _ = try await registry.consume(ticketID: used.ticketID, nowUnixSeconds: now)
            }
        }
    }

    @Test("A short code keeps its own life, and a purge removes it on the monotonic clock")
    func purgeUsesBothClocks() async {
        let uptime = Mutex(ContinuousClock.now)
        let registry = PairingRegistry(monotonicNow: { uptime.withLock { $0 } })
        let ticket = await registry.issueTicket(mode: .qrCode, nowUnixSeconds: 10000, ttlSeconds: 5)
        uptime.withLock { $0 += .seconds(5) }

        await registry.purgeExpired(nowUnixSeconds: 9000)

        await #expect(throws: NetworkAdapterError.pairingNotActive) {
            _ = try await registry.consume(ticketID: ticket.ticketID, nowUnixSeconds: 9000)
        }
    }

    @Test(
        "A clock that goes back does not give the owner more time [control:approval-clock-step]",
        .loopbackNetwork,
        .timeLimit(.minutes(1))
    )
    func clockStepDoesNotExtendTheQuestion() async throws {
        let hostKey = NoisePrivateKey()
        let wallSeconds = Mutex<Int64>(10000)
        let uptime = Mutex(ContinuousClock.now)
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            pairingRegistry: PairingRegistry(monotonicNow: { uptime.withLock { $0 } }),
            clock: { wallSeconds.withLock { $0 } },
            manualSASVerifier: { _ in
                try? await Task.sleep(for: .seconds(60))
                return false
            }
        )
        let clock = ManualTestClock()
        await server.arbiter.wait(on: makeWaitClock(clock: clock, origin: .now))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        await server.setSessionEventHandler { event in
            if case .pairingStarted = event {
                wallSeconds.withLock { $0 -= 3600 }
                uptime.withLock { $0 += .seconds(119) }
            }
        }
        let ticket = await server.beginPairing(mode: .manualDetails)
        let pairing = Task {
            _ = try await ClientQuicTransport().pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                approvalWait: PairingApprovalWait(seconds: 5, pingSeconds: 1),
                onProvisionalSAS: { _ in }
            )
        }

        try await clock.waitUntilPendingSleepCount(atLeast: 1)
        clock.advance(by: .seconds(1))
        await #expect(throws: NetworkAdapterError.manualVerificationDenied) { try await pairing.value }
    }

    @Test(
        "The ticket decides if the Mac asks, also when the phone shows the digits [control:pairing-ticket-asks]",
        .loopbackNetwork,
        arguments: [(PairingChannelMode.qrCode, 0), (.manualDetails, 1)]
    )
    func ticketDecidesIfTheMacAsks(mode: PairingChannelMode, questions: Int) async throws {
        let hostKey = NoisePrivateKey()
        let asked = Mutex<[String]>([])
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            manualSASVerifier: { request in
                asked.withLock { $0.append(request.shortAuthenticationString) }
                return true
            }
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        let ticket = await server.beginPairing(mode: mode)
        let shown = Mutex<[String]>([])
        let phone = ClientQuicTransport()
        let digits = try await phone.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            onProvisionalSAS: { code in shown.withLock { $0.append(code) } }
        )

        #expect(shown.withLock { $0 } == [digits])
        #expect(asked.withLock { $0 } == Array(repeating: digits, count: questions))
        await phone.close()
    }

    @Test(
        "Only the phone that knows the secret of a code uses it up [control:pairing-code-needs-proof]",
        .loopbackNetwork,
        arguments: [true, false]
    )
    func copiedTicketDoesNotSpendTheCode(isValidMessage: Bool) async throws {
        let hostKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: InMemoryPeerStore())
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        let ticket = await server.beginPairing(mode: .qrCode)
        let listenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: listenerID)
        var attacker = try HandshakeState(
            pattern: .ikPSK2,
            role: .initiator,
            localStatic: NoisePrivateKey(),
            remoteStatic: hostKey.publicKey,
            prologue: HostQuicConfiguration.protocolPrologue,
            preSharedKey: .generate()
        )
        let message1 = try isValidMessage ? attacker.writeMessage() : Data(repeating: 0x41, count: 96)

        await #expect(throws: NetworkAdapterError.self) {
            _ = try await arbiter.authenticateClientMessage(
                .pairing(ticketID: ticket.ticketID, noiseMessage1: message1),
                routeContext: PeerRouteContext(
                    listenerID: listenerID,
                    acceptedEpoch: 1,
                    transportKind: .localNetwork,
                    remoteAddress: nil,
                    tailscalePeerIdentity: nil,
                    tailscaleLocalAPIGeneration: nil,
                    requiresQuickTunnelApproval: false
                ),
                on: UnusedPowerActionWireChannel()
            )
        }
        let phone = ClientQuicTransport()
        _ = try await phone.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey
        )

        #expect(await arbiter.activePeerPublicKey != nil)
        await phone.close()
    }

    struct DigitCase: Sendable {
        let mode: PairingChannelMode
        let isQuickTunnel: Bool
        let answers: Int
    }

    @Test(
        "A code that needs digits answers 16 first messages at most [control:pairing-digit-answers]",
        arguments: [
            DigitCase(mode: .manualDetails, isQuickTunnel: false, answers: 16),
            DigitCase(mode: .qrCode, isQuickTunnel: true, answers: 16),
            DigitCase(mode: .qrCode, isQuickTunnel: false, answers: 40)
        ]
    )
    func codeWithDigitsHasALimit(_ row: DigitCase) async {
        let hostKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: InMemoryPeerStore())
        let ended = Mutex<[UUID]>([])
        await arbiter.setSessionEventHandler { event in
            if case let .pairingFailed(offerID) = event {
                ended.withLock { $0.append(offerID) }
            }
        }
        let listenerID = UUID()
        await arbiter.registerListenerEpoch(1, for: listenerID)
        let ticket = await arbiter.issuePairingOffer(mode: row.mode, ttlSeconds: 120, preSharedKey: .generate())
        let route = PeerRouteContext(
            listenerID: listenerID,
            acceptedEpoch: 1,
            transportKind: row.isQuickTunnel ? .cloudflareQuickTunnel : .localNetwork,
            remoteAddress: nil,
            tailscalePeerIdentity: nil,
            tailscaleLocalAPIGeneration: nil,
            requiresQuickTunnelApproval: row.isQuickTunnel
        )
        for _ in 0 ..< row.answers {
            await #expect(throws: NetworkAdapterError.connectionClosed) {
                try await Self.firstMessage(for: ticket, hostKey: hostKey, route: route, to: arbiter)
            }
        }
        let needsDigits = row.mode == .manualDetails || row.isQuickTunnel
        #expect(ended.withLock { $0 } == (needsDigits ? [ticket.offerID] : []))
        await #expect(throws: needsDigits ? NetworkAdapterError.pairingNotActive : .connectionClosed) {
            try await Self.firstMessage(for: ticket, hostKey: hostKey, route: route, to: arbiter)
        }
        #expect(ended.withLock { $0.count } == (needsDigits ? 1 : 0))

        let next = await arbiter.issuePairingOffer(mode: row.mode, ttlSeconds: 120, preSharedKey: .generate())
        await #expect(throws: NetworkAdapterError.connectionClosed) {
            try await Self.firstMessage(for: next, hostKey: hostKey, route: route, to: arbiter)
        }
    }

    @Test("Answers that wait at the same time also count [control:pairing-digit-answers-together]")
    func waitingAnswersCount() async {
        let registry = PairingRegistry()
        let ticket = await registry.issueTicket(mode: .manualDetails, nowUnixSeconds: 10000)
        let taken = (0 ..< 20).map { _ in registry.takeDigitAnswer(for: ticket) }
        #expect(taken == Array(repeating: true, count: 16) + Array(repeating: false, count: 4))
        #expect(registry.endAfterLastDigitAnswer(ticket))
        #expect(!registry.endAfterLastDigitAnswer(ticket))
        #expect(!registry.isOfferCurrent(ticket.offerID))
    }

    @Test("A phone that proved the code keeps it while other answers fail [control:pairing-digit-proved]")
    func provedCodeStays() async throws {
        let registry = PairingRegistry()
        let ticket = await registry.issueTicket(mode: .manualDetails, nowUnixSeconds: 10000)
        for _ in 0 ..< 16 {
            #expect(registry.takeDigitAnswer(for: ticket))
        }
        _ = try await registry.consume(ticketID: ticket.ticketID, nowUnixSeconds: 10000)
        #expect(!registry.endAfterLastDigitAnswer(ticket))
        #expect(registry.isOfferCurrent(ticket.offerID))
    }

    private static func firstMessage(
        for ticket: PairingTicket,
        hostKey: NoisePrivateKey,
        route: PeerRouteContext,
        to arbiter: HostSessionArbiter
    ) async throws {
        var device = try HandshakeState(
            pattern: .ikPSK2,
            role: .initiator,
            localStatic: NoisePrivateKey(),
            remoteStatic: hostKey.publicKey,
            prologue: route.transportKind.noisePrologue,
            preSharedKey: ticket.preSharedKey
        )
        _ = try await arbiter.authenticateClientMessage(
            .pairing(ticketID: ticket.ticketID, noiseMessage1: device.writeMessage()),
            routeContext: route,
            on: UnusedPowerActionWireChannel()
        )
    }
}
