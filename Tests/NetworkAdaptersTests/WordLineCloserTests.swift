import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("The Mac closes a line for words", .loopbackNetwork, .timeLimit(.minutes(1)))
struct WordLineCloserTests {
    enum Closer: CaseIterable, Sendable {
        case removedPhone, stoppedListener, newListener, updateRelaunch
    }

    @Test("Each closer of the Mac ends the line at once [control:word-closers]", arguments: Closer.allCases)
    func closersEndTheLine(closer: Closer) async throws {
        let mac = try await LineMac.start()
        let phone = try await mac.openLine()
        let line = try #require(await mac.nextLine())
        switch closer {
        case .removedPhone:
            try await mac.arbiter.revokePeer(publicKey: mac.phoneKey.publicKey)
        case .stoppedListener:
            await mac.server.stop()
        case .newListener:
            let listenerID = try #require(await mac.arbiter.wordLines.open?.route.listenerID)
            await mac.arbiter.advanceListenerEpoch(.max, for: listenerID)
        case .updateRelaunch:
            let pad = ClientQuicTransport(clientStaticKey: mac.padKey)
            _ = try await pad.connect(host: "127.0.0.1", port: mac.port, hostPublicKey: mac.hostKey.publicKey)
            _ = try await negotiateTestSession(on: mac.arbiter, send: pad.sendFrame, receive: pad.receiveFrame)
            let sessionID = try #require(await mac.arbiter.activeSessionID)
            #expect(await mac.arbiter.tryCommitHostUpdateRelaunchForActiveSession(sessionID: sessionID) { true }
                == .accepted)
            await pad.close()
        }
        #expect(await line.line.next() == nil)
        #expect(await phone.next() == nil)
        #expect(await mac.arbiter.wordLines.open == nil)
        await phone.close()
        await mac.server.stop()
    }

    @Test("A send in flight at the revoke gets no farewell on its cipher [control:word-revoke-send]")
    func revokeSharesNoNumber() async throws {
        let mac = try await LineMac.start()
        let phone = ClientQuicTransport(clientStaticKey: mac.phoneKey)
        _ = try await phone.connect(host: "127.0.0.1", port: mac.port, hostPublicKey: mac.hostKey.publicKey)
        let farewells = LineMac.Count()
        let sessionID = try await mac.arbiter.holdASend(on: SlowClosingChannel(
            farewell: { farewells.add() },
            closing: {}
        ))
        try await mac.arbiter.openLine(
            of: mac.phoneKey.publicKey,
            on: SlowClosingChannel(closing: { [arbiter = mac.arbiter] in
                await arbiter.finishInFlightControlSend(for: sessionID)
            })
        )
        try await mac.arbiter.revokePeer(publicKey: mac.phoneKey.publicKey)
        #expect(await mac.arbiter.inFlightControlSends.isEmpty)
        #expect(farewells.withLock(\.self) == 0)
        await phone.close()
        await mac.server.stop()
    }

    @Test("A word that Ask took just before the revoke counts no more [control:word-revoke-taken]")
    func revokeReachesATakenWord() async throws {
        let mac = try await LineMac.start()
        let counts = AsyncStream<Bool>.makeStream()
        await mac.arbiter.setWordLineHandler { [arbiter = mac.arbiter, key = mac.phoneKey.publicKey] open in
            let word = await open.line.next()
            counts.continuation.yield(word == .hears(LineMac.words) && open.line.isAuthorized)
            try? await arbiter.revokePeer(publicKey: key)
            counts.continuation.yield(open.line.isAuthorized)
            counts.continuation.finish()
        }
        let phone = try await mac.openLine()
        await phone.send(.hears(LineMac.words))
        #expect(await counts.stream.reduce(into: []) { $0.append($1) } == [true, false])
        #expect(await phone.next() == nil)
        await mac.server.stop()
    }

    @Test("Each frame checks the phone again [control:word-frame-check]")
    func eachFrameChecksThePhone() async throws {
        let mac = try await LineMac.start()
        let phone = try await mac.openLine()
        let line = try #require(await mac.nextLine())
        await mac.arbiter.forgetPhone(mac.phoneKey.publicKey)
        await phone.send(.hears(LineMac.words))
        #expect(await line.line.next() == nil)
        #expect(await phone.next() == nil)
        await mac.server.stop()
    }

    @Test("A goodbye leaves also when a message comes in the same moment [control:word-goodbye-race]")
    func goodbyeOutlivesAMessage() async throws {
        typealias PhoneLink = WordLineLink<PhoneWords, MacEar>
        let channel = OneFrameChannel()
        let link = Mutex<PhoneLink?>(nil)
        let checks = Mutex(0)
        let phone = try PhoneLink(channel: channel, transport: Self.sealedTransport()) {
            let isFirst = checks.withLock { checks in
                checks += 1
                return checks == 1
            }
            if isFirst {
                await link.withLock(\.self)?.close(saying: .closed(.stopped))
            } else {
                try? await Task.sleep(for: .milliseconds(50))
            }
            return true
        }
        link.withLock { $0 = phone }
        await phone.run()
        #expect(channel.sentFrames == 1)
    }

    private static func sealedTransport() throws -> TransportSession {
        let (phone, mac) = (NoisePrivateKey(), NoisePrivateKey())
        let prologue = Data("vetro-v1".utf8)
        var initiator = try HandshakeState(
            pattern: .ik, role: .initiator, localStatic: phone, remoteStatic: mac.publicKey, prologue: prologue
        )
        var responder = try HandshakeState(pattern: .ik, role: .responder, localStatic: mac, prologue: prologue)
        _ = try responder.readMessage(initiator.writeMessage())
        _ = try initiator.readMessage(responder.writeMessage())
        return try initiator.finalize()
    }
}

private final class OneFrameChannel: HostSessionWireChannel {
    private struct State {
        var reads = 0
        var sent = 0
    }

    private let state = Mutex(State())
    private let closing = AsyncStream<Void>.makeStream()

    var sentFrames: Int {
        state.withLock(\.sent)
    }

    func sendHandshakeBytes(_: Data) async throws(NetworkAdapterError) {}

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        throw .connectionClosed
    }

    func sendEncryptedFrame(
        _: Data,
        performAuthorizedSubmit _: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        state.withLock { $0.sent += 1 }
        closing.continuation.finish()
        return true
    }

    func sendSelectedEncryptedFrame(_: @escaping SelectedCiphertextSubmit) async throws(NetworkAdapterError) {}

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        let isFirst = state.withLock { state in
            state.reads += 1
            return state.reads == 1
        }
        if isFirst {
            return Data([1])
        }
        for await _ in closing.stream {}
        throw .connectionClosed
    }

    func setDisconnectHandler(_: (@Sendable () -> Void)?) async {}

    func close() async {
        closing.continuation.finish()
    }
}
