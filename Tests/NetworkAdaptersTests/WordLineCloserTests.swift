import CoreProtocol
import CryptoNoise
import Foundation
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
}
