import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("The first address that answers", .timeLimit(.minutes(1)))
struct FirstAnswerTests {
    enum Answer: Sendable {
        case after(Duration)
        case refusal(NetworkAdapterError)
        case never
    }

    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let answers: [Answer]
        let selected: Int
        let remaining: [Int]
    }

    struct Cost: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let question: Duration
        let cost: Duration
    }

    static let costs = [
        Cost(testDescription: "Tailscale, 60 ms to the Mac", question: .milliseconds(3 * 60), cost: .zero),
        Cost(testDescription: "Tailscale, 150 ms", question: .milliseconds(3 * 150), cost: .milliseconds(200)),
        Cost(
            testDescription: "Cloudflare, 20 ms to its edge and 60 ms to the Mac",
            question: .milliseconds(4 * 20 + 5 * 60),
            cost: .milliseconds(130)
        ),
        Cost(
            testDescription: "Cloudflare, 50 ms and 150 ms",
            question: .milliseconds(4 * 50 + 5 * 150),
            cost: .milliseconds(700)
        )
    ]

    static let lan = TransportRoute.localNetwork(host: "192.168.1.42", port: 47800)

    static let cases = [
        Case(
            testDescription: "a silent local address holds back only a short time",
            answers: [.never, .after(.milliseconds(20)), .never],
            selected: 1,
            remaining: [2, 0]
        ),
        Case(
            testDescription: "a local address that answers a little later still wins",
            answers: [.after(.milliseconds(150)), .after(.zero)],
            selected: 0,
            remaining: [1]
        ),
        Case(
            testDescription: "a slow local address wins when no other one answers",
            answers: [.after(.milliseconds(700)), .never],
            selected: 0,
            remaining: [1]
        ),
        Case(
            testDescription: "an address that failed gets no connection later",
            answers: [.after(.milliseconds(150)), .refusal(.connectionFailed("closed")), .never],
            selected: 0,
            remaining: [2]
        ),
        Case(
            testDescription: "an address that fails holds back nothing",
            answers: [.refusal(.connectionFailed("closed")), .never, .after(.zero)],
            selected: 2,
            remaining: [1]
        )
    ]

    @Test(
        "A silent address costs almost no time, and a better one wins when it answers [control:first-answer-order]",
        arguments: cases
    )
    func bestAnswerWins(example: Case) async {
        let begin = ContinuousClock.now
        let outcome = await ask(example.answers)
        #expect(ContinuousClock.now - begin < .seconds(5))
        guard case let .selected(index, _, remaining) = outcome else {
            Issue.record("No address was selected: \(outcome)")
            return
        }
        #expect(index == example.selected)
        #expect(remaining == example.remaining)
    }

    @Test("A refusal of the real Mac ends the search, and only silence gives no answer [control:first-answer-refusal]")
    func refusalEndsTheSearch() async {
        let refused = await ask([.never, .refusal(.unauthorizedPeer), .never])
        guard case .terminal(.unauthorizedPeer) = refused else {
            Issue.record("The refusal did not end the search: \(refused)")
            return
        }
        let failed = await ask([.refusal(.requestTimedOut), .refusal(.connectionFailed("closed"))])
        guard case .exhausted(.connectionFailed("closed")) = failed else {
            Issue.record("The search has no last reason: \(failed)")
            return
        }
    }

    @Test(
        "A phone at home asks nothing over the internet, and elsewhere it asks each address [control:first-answer-few]"
    )
    func fewQuestions() async throws {
        let lan = Self.lan
        let node = try TransportRoute.parse("ts://studio.tail1234.ts.net")
        let tunnel = try TransportRoute.parse("cf://mac.example.com")

        #expect(await asked(of: [lan, node, tunnel], silent: []) == [lan])
        #expect(await asked(of: [lan, node, tunnel], silent: [lan]) == [lan, node, tunnel])
        #expect(await asked(of: [lan, node], silent: [lan]) == [lan, node])
    }

    @Test("A silent remote address does not win against a slow local Mac [control:first-answer-silent-remote]")
    func silentRemoteAddressNeverWins() async throws {
        let outcome = try await OrderedRouteProbe.firstAnswer(
            of: [Self.lan, .parse("ts://studio.tail1234.ts.net")],
            remoteLimit: .seconds(5),
            isHostWideTerminal: OrderedRouteProbe.defaultHostWideTerminal
        ) { index, _ throws(NetworkAdapterError) in
            try? await Task.sleep(for: index == 0 ? .milliseconds(700) : .seconds(5))
            guard index == 0 else {
                throw .requestTimedOut
            }
        }
        guard case let .selected(index, _, _) = outcome else {
            Issue.record("No address was selected: \(outcome)")
            return
        }
        #expect(index == 0)
    }

    @Test("Two addresses with the same name get one question each [control:first-answer-same-name]")
    func equalNamesAreTwoAddresses() async {
        let outcome = await OrderedRouteProbe.firstAnswer(
            of: [Self.lan, Self.lan],
            remoteLimit: .seconds(5),
            isHostWideTerminal: OrderedRouteProbe.defaultHostWideTerminal
        ) { index, _ throws(NetworkAdapterError) in
            guard index == 1 else {
                throw .connectionFailed("closed")
            }
        }
        guard case .selected(1, _, []) = outcome else {
            Issue.record("The second address did not win: \(outcome)")
            return
        }
    }

    @Test("The question at the only remote address costs little [control:first-answer-cost]", arguments: costs)
    func questionAwayFromHomeCostsLittle(example: Cost) async throws {
        let clock = ManualTestClock()
        let origin = ContinuousClock.now
        let time = makeTailnetWaitClock(clock: clock, origin: origin)
        let routes = try [Self.lan, .parse("ts://studio.tail1234.ts.net")]

        let selectedAt = await withTaskExecutorPreference(IdleTimeExecutor(clock: clock)) {
            let outcome = await OrderedRouteProbe.firstAnswer(
                of: routes,
                remoteLimit: .seconds(15),
                now: origin,
                sleepUntil: time.sleepUntil,
                isHostWideTerminal: OrderedRouteProbe.defaultHostWideTerminal
            ) { index, deadline throws(NetworkAdapterError) in
                try? await time.sleepUntil(index == 0 ? deadline : time.now() + example.question)
                guard index == 1 else {
                    throw .requestTimedOut
                }
            }
            return if case .selected(1, _, _) = outcome { clock.now.offset } else { Duration?.none }
        }

        #expect(selectedAt == OrderedRouteProbe.defaultHoldBack + example.cost)
    }

    @Test("A question opens no Session and spends no pairing code [control:first-answer-code]")
    func questionSpendsNoCode() async throws {
        let (hostKey, phoneKey) = (NoisePrivateKey(), NoisePrivateKey())
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "phone", name: "iPhone", publicKey: phoneKey.publicKey, pairedAtUnixSeconds: 100)
            ]),
            defaultInputEnabled: true
        )
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        let ticket = await arbiter.beginPairing(mode: .qrCode)

        for _ in 0 ..< 3 {
            _ = try await ClientQuicTransport(clientStaticKey: phoneKey)
                .probe(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }
        #expect(await arbiter.activeSessionID == nil)

        let newPhone = ClientQuicTransport()
        _ = try await newPhone.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey
        )
        #expect(await arbiter.activeSessionID != nil)
        await newPhone.close()
        await server.stop()
    }

    private func asked(of routes: [TransportRoute], silent: [TransportRoute]) async -> Set<TransportRoute> {
        let asked = Mutex<Set<TransportRoute>>([])
        _ = await OrderedRouteProbe.firstAnswer(
            of: routes,
            remoteLimit: .seconds(5),
            isHostWideTerminal: OrderedRouteProbe.defaultHostWideTerminal
        ) { index, _ throws(NetworkAdapterError) in
            asked.withLock { _ = $0.insert(routes[index]) }
            if silent.contains(routes[index]) {
                try? await Task.sleep(for: .seconds(5))
                throw .requestTimedOut
            }
        }
        return asked.withLock { $0 }
    }

    private func ask(_ answers: [Answer]) async -> OrderedProbeOutcome<Int> {
        let now = ContinuousClock.now
        let schedule = answers.indices.map { index in
            ScheduledRouteProbe(
                route: .localNetwork(host: "10.0.0.\(index)", port: 47800),
                startAt: now,
                deadline: now + .seconds(20)
            )
        }
        return await OrderedRouteProbe.preferred(schedule) { index, _ throws(NetworkAdapterError) in
            switch answers[index] {
            case let .after(delay):
                try? await Task.sleep(for: delay)
                return index
            case let .refusal(error):
                throw error
            case .never:
                try? await Task.sleep(for: .seconds(20))
                throw .requestTimedOut
            }
        }
    }
}
