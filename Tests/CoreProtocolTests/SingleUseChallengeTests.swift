import CoreProtocol
import Foundation
import Testing

@Suite("Single-Use Challenge Tests")
struct SingleUseChallengeTests {
    private let start = ContinuousClock.now
    private let id = UUID()
    private let holder = ChallengeHolder(sessionID: UUID(), peerKeyHex: "aa")

    @Test("A challenge lives for its lifetime and no longer [control:challenge-lifetime]")
    func challengeLivesForItsLifetime() {
        let challenge = challenge(nonce: Data([1, 2, 3]))

        #expect(challenge.isAlive(at: start + .seconds(30)))
        #expect(!challenge.isAlive(at: start + .seconds(30) + .nanoseconds(1)))
    }

    @Test("Only the same phone in the same Session with the same value matches [control:challenge-match]")
    func onlyTheExactAnswerMatches() {
        let nonce = Data([1, 2, 3])
        let challenge = challenge(nonce: nonce)
        let otherSession = ChallengeHolder(sessionID: UUID(), peerKeyHex: holder.peerKeyHex)
        let otherPhone = ChallengeHolder(sessionID: holder.sessionID, peerKeyHex: "bb")

        #expect(challenge.matches(id: id, nonce: nonce, from: holder))
        #expect(!challenge.matches(id: UUID(), nonce: nonce, from: holder))
        #expect(!challenge.matches(id: id, nonce: nonce, from: otherSession))
        #expect(!challenge.matches(id: id, nonce: nonce, from: otherPhone))
        for wrong in [Data([0, 2, 3]), Data([1, 2, 4]), Data([1, 2]), Data([1, 2, 3, 0]), Data()] {
            #expect(!challenge.matches(id: id, nonce: wrong, from: holder))
        }
    }

    @Test("A window gives its places back one by one [control:sliding-window]")
    func windowGivesPlacesBackOneByOne() {
        var window = SlidingWindow(limit: 2, length: .seconds(60))
        window.use(at: start)
        #expect(window.placesLeft(at: start) == 1)
        window.use(at: start + .seconds(10))

        #expect(window.placesLeft(at: start + .seconds(59)) == 0)
        #expect(window.placesLeft(at: start + .seconds(60)) == 1)
        #expect(window.placesLeft(at: start + .seconds(70)) == 2)
    }

    private func challenge(nonce: Data) -> SingleUseChallenge {
        SingleUseChallenge(id: id, nonce: nonce, holder: holder, issuedAt: start, lifetime: .seconds(30))
    }
}
