import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("A line for words is not a Session", .loopbackNetwork, .timeLimit(.minutes(1)))
struct WordLineNetworkTests {
    @Test("Words reach the Mac with no Session, and the connection gives its place back [control:word-no-session]")
    func wordsOpenNoSession() async throws {
        let macClock = ManualTestClock()
        let mac = try await LineMac.start(handshakeSeconds: 0.4, timing: WordLineTiming(clock: macClock))
        let phone = try await mac.openLine()
        await phone.send(.listens)
        let line = try #require(await mac.nextLine())
        #expect(line.peerPublicKey == mac.phoneKey.publicKey)
        #expect(await line.line.next() == .listens)
        await line.line.send(.state(LineMac.listening))
        #expect(await phone.next() == .state(LineMac.listening))
        await phone.send(.hears(LineMac.words))
        #expect(await line.line.next() == .hears(LineMac.words))

        #expect(await mac.arbiter.activeSessionID == nil)
        #expect(mac.connectedSessions.withLock(\.self) == 0)
        try await waitForNetworkTestCondition(label: "The open line holds no place for a new connection") {
            await mac.server.activeUnauthenticatedConnectionCount == 0
        }
        #expect(await mac.arbiter.wordLines.open != nil)
        await line.line.close(saying: .ended(.passwordField))
        #expect(await phone.next() == .ended(.passwordField))
        try await macClock.passTheLongestClose()
        #expect(await phone.next() == nil)
        #expect(await line.line.next() == nil)
        try await mac.waitForNoLine()
        await mac.server.stop()
    }

    @Test("A Session of another device goes on beside the line [control:word-beside-session]")
    func sessionOfAnotherDeviceStays() async throws {
        let mac = try await LineMac.start()
        let pad = ClientQuicTransport(clientStaticKey: mac.padKey)
        _ = try await pad.connect(host: "127.0.0.1", port: mac.port, hostPublicKey: mac.hostKey.publicKey)
        _ = try await negotiateTestSession(on: mac.arbiter, send: pad.sendFrame, receive: pad.receiveFrame)
        let sessionID = try #require(await mac.arbiter.activeSessionID)
        let phone = try await mac.openLine()
        await phone.send(.listens)
        #expect(await mac.nextLine()?.line.next() == .listens)
        #expect(await mac.arbiter.activeSessionID == sessionID)
        await phone.close()
        await pad.close()
        await mac.server.stop()
    }

    @Test("A phone that lends its ears ends its own old Session first [control:word-own-session]")
    func ownSessionEndsFirst() async throws {
        let mac = try await LineMac.start()
        let older = ClientQuicTransport(clientStaticKey: mac.phoneKey)
        _ = try await older.connect(host: "127.0.0.1", port: mac.port, hostPublicKey: mac.hostKey.publicKey)
        #expect(await mac.arbiter.activeSessionID != nil)
        let phone = try await mac.openLine()
        #expect(await mac.arbiter.activeSessionID == nil)
        #expect(await mac.nextLine() != nil)
        await phone.close()
        await older.close()
        await mac.server.stop()
    }

    @Test("One line at a time: the same phone replaces it, another phone hears that it is busy [control:word-one-line]")
    func oneLineAtATime() async throws {
        let mac = try await LineMac.start()
        let first = try await mac.openLine()
        let firstOnTheMac = try #require(await mac.nextLine())
        guard case .refused(.busy) = await mac.answer(to: mac.padKey) else {
            Issue.record("A second phone took the line")
            return
        }
        await first.send(.listens)
        #expect(await firstOnTheMac.line.next() == .listens)

        let second = try await mac.openLine()
        let secondOnTheMac = try #require(await mac.nextLine())
        #expect(await first.next() == nil)
        #expect(await firstOnTheMac.line.next() == nil)
        await second.send(.listens)
        #expect(await secondOnTheMac.line.next() == .listens)
        await second.close()
        try await mac.waitForNoLine()
        await mac.server.stop()
    }

    @Test("A copied first message opens nothing and ends no line [control:word-copied-message]")
    func copiedMessageOpensNothing() async throws {
        let mac = try await LineMac.start()
        let phone = try await mac.openLine()
        let line = try #require(await mac.nextLine())
        let copies = ClientQuicTransport(clientStaticKey: mac.phoneKey)
        var initiator = try await copies.makeInitiator(
            pattern: .ik,
            hostPublicKey: mac.hostKey.publicKey,
            preSharedKey: nil
        )
        let sealed = HandshakeWireMode.wordLine.sealedKind
        let message = try await copies.writeInitiatorMessage1(&initiator, payload: sealed)
        let channel = try await copies.openReadyStreamChannel(
            to: copies.quicEndpoint(host: "127.0.0.1", port: mac.port),
            lifetime: CompositeSocketLifetime(),
            connectTimeoutSeconds: 2
        )
        try await channel.sendRaw(HandshakeClientMessage.wordLine(noiseMessage1: message).encode())
        guard case .accepted = try await HandshakeServerResponse.read(from: channel) else {
            Issue.record("The Mac refused a first message of a paired phone")
            return
        }
        try await channel.sendLengthPrefixedCiphertext(Data(repeating: 7, count: 40))
        await #expect(throws: NetworkAdapterError.self) {
            guard case .ready = try await HandshakeFinalResponse.read(from: channel) else {
                throw NetworkAdapterError.connectionClosed
            }
        }
        await phone.send(.listens)
        #expect(await line.line.next() == .listens)
        #expect(mac.lineCount.withLock(\.self) == 1)
        await phone.close()
        await mac.server.stop()
    }

    @Test("A first message of another kind opens no line, and a word line opens nothing else [control:word-kind]")
    func kindIsExact() async throws {
        let mac = try await LineMac.start()
        let modes: [(HandshakeWireMode, (Data) -> HandshakeClientMessage)] = [
            (.reconnect, HandshakeClientMessage.reconnect), (.probe, HandshakeClientMessage.probe),
            (.status, HandshakeClientMessage.status), (.wordLine, HandshakeClientMessage.wordLine)
        ]
        for (sealed, _) in modes {
            for (sent, header) in modes where sealed != sent {
                let error = await mac.errorOfTheMac(sealed: sealed.sealedKind, header: header)
                #expect(error == .noise(.authenticationFailed), "\(sealed) sent as \(sent)")
            }
        }
        #expect(await mac.errorOfTheMac(sealed: Data(), header: HandshakeClientMessage.wordLine)
            == .noise(.authenticationFailed))
        let long = Data(repeating: 1, count: 257)
        #expect(throws: NetworkAdapterError.self) { try HandshakeClientMessage.wordLine(noiseMessage1: long).encode() }
        let frame = try HandshakeClientMessage.wordLine(noiseMessage1: Data([1, 2, 3])).encode()
        #expect(frame.first == 6)
        #expect(try HandshakeClientMessage.decode(frame) == .wordLine(noiseMessage1: Data([1, 2, 3])))
        await mac.server.stop()
    }

    @Test("A Mac with no word line answers as an older Mac, also through a tunnel [control:word-old-mac]")
    func macWithNoLine() async throws {
        let mac = try await LineMac.start(takesWords: false)
        guard case .refused(.hostTooOld) = await mac.answer(to: mac.phoneKey) else {
            Issue.record("The phone does not know that the Mac is too old")
            return
        }
        await mac.takeWords()
        #expect(await mac.errorOfTheMac(
            sealed: HandshakeWireMode.wordLine.sealedKind,
            header: HandshakeClientMessage.wordLine,
            over: .cloudflareNamedTunnel
        ) == .invalidHandshakeHeader)
        await mac.server.stop()
    }

    @Test("In Tailscale, each dial has its own path, so an older Mac is not away [control:word-old-mac-tailscale]")
    func olderMacInTailscale() async throws {
        let mac = try await LineMac.start(takesWords: false)
        let relays = Mutex<[SilentRelay]>([])
        let client = WordLineClient(
            clientStaticKey: mac.phoneKey,
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { [port = mac.port] _ in
                let relay = SilentRelay(admitsOnePhone: true)
                relays.withLock { $0.append(relay) }
                return (try? relay.start(to: port)).map { QuicDialEndpoint(host: "127.0.0.1", port: $0) }
            }
        )
        let answer = try await client.open(
            routes: [.tailnet(TailnetRoute(magicDNSName: "mac-vetro.tail1a2b3.ts.net"))],
            hostPublicKey: mac.hostKey.publicKey,
            timeoutSeconds: 3
        )
        relays.withLock { $0.forEach { $0.stop() } }
        await mac.server.stop()
        guard case .refused(.hostTooOld) = answer else {
            Issue.record("The phone does not know that the Mac is too old: \(answer)")
            return
        }
    }

    @Test("Only a paired phone opens a line [control:word-only-paired]")
    func strangersOpenNoLine() async throws {
        let mac = try await LineMac.start()
        for key in [NoisePrivateKey(), mac.phoneKey] {
            if key.publicKey == mac.phoneKey.publicKey {
                try await mac.arbiter.revokePeer(publicKey: key.publicKey)
            }
            guard case .refused(.removedFromHost) = await mac.answer(to: key) else {
                Issue.record("A phone that is not paired opened a line")
                return
            }
        }
        #expect(mac.lineCount.withLock(\.self) == 0)
        await mac.server.stop()
    }

    @Test("A message of a Session ends the line and reaches nobody [control:word-foreign-frame]")
    func foreignFrameEndsTheLine() async throws {
        let mac = try await LineMac.start()
        let phone = ClientQuicTransport(clientStaticKey: mac.phoneKey)
        let channel = try await phone.openReadyStreamChannel(
            to: phone.quicEndpoint(host: "127.0.0.1", port: mac.port),
            lifetime: CompositeSocketLifetime(),
            connectTimeoutSeconds: 2
        )
        var session = try await phone.completeShortHandshake(.words, hostPublicKey: mac.hostKey.publicKey, on: channel)
        let line = try #require(await mac.nextLine())
        let lock = try ControlMessage.lockMac(requestID: UUID()).controlFrameBytes()
        try await channel.sendLengthPrefixedCiphertext(session.encrypt(lock))
        #expect(await line.line.next() == nil)
        #expect(mac.powerCalls.withLock(\.self) == 0)
        await channel.close()
        await mac.server.stop()
    }

    @Test("A side repeats its newest message, and 6 silent seconds end the line [control:word-silence]")
    func silenceEndsTheLine() async throws {
        let macClock = ManualTestClock()
        let phoneClock = ManualTestClock()
        let mac = try await LineMac.start(timing: WordLineTiming(clock: macClock))
        let phone = try await mac.openLine(timing: WordLineTiming(clock: phoneClock))
        let line = try #require(await mac.nextLine())
        await phone.send(.listens)
        #expect(await line.line.next() == .listens)
        try await phoneClock.waitUntilPendingSleepCount(atLeast: 2)
        phoneClock.advance(by: WordLineTiming.beat)
        #expect(await line.line.next() == .listens)
        try await macClock.waitUntilPendingSleepCount(atLeast: 2)
        macClock.advance(by: .seconds(5))
        #expect(await mac.arbiter.wordLines.open != nil)
        macClock.advance(by: .seconds(1))
        #expect(await line.line.next() == nil)
        try await mac.waitForNoLine()
        #expect(await phone.next() == nil)
        await mac.server.stop()
    }

    @Test("The last words and the reason arrive before the line closes [control:word-last-words]")
    func lastWordsArrive() async throws {
        let phoneClock = ManualTestClock()
        let mac = try await LineMac.start()
        let phone = try await mac.openLine(timing: WordLineTiming(clock: phoneClock))
        let line = try #require(await mac.nextLine())
        await phone.send(.hears(LineMac.finalWords))
        let closing = Task { await phone.close(saying: .closed(.stopped)) }
        #expect(await line.line.next() == .hears(LineMac.finalWords))
        #expect(await line.line.next() == .closed(.stopped))
        await phone.send(.hears(LineMac.words))
        try await phoneClock.passTheLongestClose()
        await closing.value
        #expect(await line.line.next() == nil)
        try await mac.waitForNoLine()
        await mac.server.stop()
    }

    @Test("A phone keeps its way open until the Mac has the last words [control:word-last-way]")
    func closeWaitsForTheMac() async throws {
        let mac = try await LineMac.start()
        let phone = try await mac.openLine()
        let line = try #require(await mac.nextLine())
        let isGone = Mutex(false)
        await phone.send(.hears(LineMac.finalWords))
        let closing = Task {
            await phone.close(saying: .closed(.stopped))
            isGone.withLock { $0 = true }
        }
        #expect(await line.line.next() == .hears(LineMac.finalWords))
        #expect(await line.line.next() == .closed(.stopped))
        let keepsItsWay = isGone.withLock { !$0 }
        #expect(keepsItsWay)
        await line.line.close()
        await closing.value
        try await mac.waitForNoLine()
        await mac.server.stop()
    }

    @Test("A phone never sends words through a tunnel, and says which way is missing [control:word-local-way]")
    func tunnelIsNoWay() async {
        let dials = Mutex<[String]>([])
        let client = WordLineClient(dialer: WordLineClient.Dialer(
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in nil },
            cloudflareAuthProvider: { _ in .none },
            sendQUIC: { _, host, _ throws(NetworkAdapterError) in
                dials.withLock { $0.append(host) }
                throw .connectionClosed
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in
                dials.withLock { $0.append("tunnel") }
                throw .connectionClosed
            }
        ))
        let tunnel = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let nearby = TransportRoute.localNetwork(host: "127.0.0.1", port: 1)
        let key = NoisePrivateKey().publicKey
        for routes in [[tunnel], [nearby, tunnel]] {
            guard case .refused(.noLocalWay) = await client.open(routes: routes, hostPublicKey: key) else {
                Issue.record("The phone does not name the missing way")
                return
            }
        }
        guard case .refused(.noAnswer) = await client.open(routes: [nearby], hostPublicKey: key) else {
            Issue.record("A Mac with no answer looks like a missing way")
            return
        }
        #expect(dials.withLock(\.self) == ["127.0.0.1", "127.0.0.1"])
    }
}
