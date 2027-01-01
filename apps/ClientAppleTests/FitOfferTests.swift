import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The offer Fit to iPhone beside the V button")
struct FitOfferTests {
    private static let phone = FitFacts(
        isOn: true,
        isBlocked: false,
        hasDisplay: false,
        isPracticeOver: true,
        earlierSessions: 0,
        pictureWidth: 402,
        macWidth: 1440
    )

    private static func facts(_ change: (inout FitFacts) -> Void) -> FitFacts {
        var next = phone
        change(&next)
        return next
    }

    @Test("The offer shows only while the Mac text is too small to read [control:fit-offer-rule]")
    func ruleOfTheOffer() {
        let shown: [(name: String, facts: FitFacts)] = [
            ("iPhone upright", Self.phone),
            ("iPhone on its side", Self.facts { $0.pictureWidth = 643 }),
            ("iPad with a large Mac display", Self.facts { ($0.pictureWidth, $0.macWidth) = (1210, 2560) }),
            ("third Session", Self.facts { $0.earlierSessions = 2 })
        ]
        let hidden: [(name: String, facts: FitFacts)] = [
            ("iPad", Self.facts { $0.pictureWidth = 1210 }),
            ("text of 8 points", Self.facts { ($0.pictureWidth, $0.macWidth) = (800, 1300) }),
            ("key off", Self.facts { $0.isOn = false }),
            ("blocked Mac", Self.facts { $0.isBlocked = true }),
            ("Vetro Display", Self.facts { $0.hasDisplay = true }),
            ("practice", Self.facts { $0.isPracticeOver = false }),
            ("fourth Session", Self.facts { $0.earlierSessions = 3 }),
            ("no picture", Self.facts { $0.pictureWidth = 0 }),
            ("one window alone", Self.facts { $0.macWidth = 0 })
        ]
        for row in shown {
            #expect(row.facts.showsPill, "\(row.name)")
        }
        for row in hidden {
            #expect(!row.facts.showsPill, "\(row.name)")
        }
    }

    @Test("One Session counts one time, and the key is off with no saved value [control:fit-offer-sessions]")
    func eachSessionCountsOneTime() throws {
        let defaults = try #require(UserDefaults(suiteName: "fit-offer-\(UUID().uuidString)"))
        #expect(FitOfferMemory.load(from: defaults) == FitOfferMemory())
        #expect(FitOfferMemory.load(from: nil) == FitOfferMemory())
        defaults.set(true, forKey: "uk.co.comonad.vetro.client.fitOffer")
        var offer = FitOfferMemory.load(from: defaults)
        for earlier in 0 ..< 4 {
            let session = UUID()
            #expect(offer.earlierSessions(than: session) == earlier)
            let counts = [offer.count(session), offer.count(session)]
            #expect(counts == [true, false])
            #expect(offer.earlierSessions(than: session) == earlier)
            offer.save(to: defaults)
        }
        #expect(FitOfferMemory.load(from: defaults) == FitOfferMemory(isOn: true, sessions: 4))
    }

    @Test("Each device reads its own name [control:fit-device-name]", arguments: [
        ("iPad17,1", "iPad"), ("iPhone18,2", "iPhone"), (nil, "iPhone")
    ] as [(String?, String)])
    func deviceHasItsName(identifier: String?, name: String) {
        #expect(ThisDevice.kind(of: identifier) == name)
    }

    @MainActor
    @Test("With the key off, a Session shows no offer, and the first show counts [control:fit-offer-key]")
    func keyDecidesInASession() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        store.applyDisplaysUpdated([
            DisplayDescriptor(id: 1, name: "Display 1", width: 1440, height: 900, scaleFactor: 2)
        ])
        store.touchAndToolbar.practice = nil
        store.touchAndToolbar.hasEndedPractice = true
        store.pictureRegionChanged(to: CGSize(width: 402, height: 251))
        #expect(store.fitPill == nil)

        store.productivity.fitOffer.isOn = true
        #expect(store.fitPill == .offer)
        store.fitOfferShown()
        store.fitOfferShown()
        #expect(store.productivity.fitOffer.sessions == 1 && store.fitPill == .offer)
        store.startFit(isPad: true)
        #expect(store.fitPill == .working)
        await store.disconnect(reason: "test complete")
    }
}
