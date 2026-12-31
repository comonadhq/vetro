import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

private let street = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)
private let wifi = NetworkPathSnapshot(isSatisfied: true, kind: .wifi)

struct AwayCardCase: Sendable {
    let facts: AwayFacts
    let card: AwayCard?
}

@MainActor
@Suite("A Mac can work away from its Wi-Fi", .serialized, .timeLimit(.minutes(2)))
struct AwayAccessTests {
    @Test("One step is next for each way of a Mac [control:away-step]", arguments: [
        (TailnetReach.lanOnly, false, AwayStep.setUpMac),
        (.lanOnly, true, .ready),
        (.signIn, false, .connectDevice(.signIn)),
        (.signIn, true, .connectDevice(.signIn)),
        (.awaitingApproval, false, .connectDevice(.awaitingApproval)),
        (.findingRoute, false, .connectDevice(.findingRoute)),
        (.ready, false, .ready),
        (.connected, false, .ready)
    ])
    func oneStepIsNext(reach: TailnetReach, hasCloudflare: Bool, step: AwayStep) {
        #expect(AwayStep(reach: reach, hasCloudflare: hasCloudflare) == step)
    }

    @Test("Each state of a Mac has at most one card [control:away-card]", arguments: [
        AwayCardCase(facts: AwayFacts(step: .setUpMac, state: .checking), card: nil),
        AwayCardCase(facts: AwayFacts(step: .setUpMac, state: .missed(.noAnswerHere)), card: nil),
        AwayCardCase(facts: AwayFacts(step: .setUpMac, state: .missed(.awayFromItsWiFi)), card: .away),
        AwayCardCase(
            facts: AwayFacts(step: .setUpMac, state: .missed(.awayFromItsWiFi), wish: .remind),
            card: nil
        ),
        AwayCardCase(
            facts: AwayFacts(step: .setUpMac, state: .missed(.awayFromItsWiFi), wish: .closed, isAskedNow: true),
            card: .away
        ),
        AwayCardCase(
            facts: AwayFacts(step: .setUpMac, state: .known(.awake, battery: nil), wish: .remind, isHere: true),
            card: .back
        ),
        AwayCardCase(
            facts: AwayFacts(step: .setUpMac, state: .known(.awake, battery: nil), wish: .closed, isHere: true),
            card: nil
        ),
        AwayCardCase(
            facts: AwayFacts(step: .connectDevice(.signIn), state: .known(.awake, battery: nil), isHere: true),
            card: nil
        ),
        AwayCardCase(
            facts: AwayFacts(step: .connectDevice(.signIn), state: .missed(.outOfReach)),
            card: .help(.signIn)
        ),
        AwayCardCase(
            facts: AwayFacts(step: .connectDevice(.awaitingApproval), state: .missed(.outOfReach)),
            card: nil
        ),
        AwayCardCase(
            facts: AwayFacts(step: .connectDevice(.contactingTailscale), state: .checking),
            card: .help(.contactingTailscale)
        ),
        AwayCardCase(
            facts: AwayFacts(step: .connectDevice(.findingRoute), state: .known(.awake, battery: nil), isHere: true),
            card: nil
        ),
        AwayCardCase(facts: AwayFacts(step: .ready, state: .missed(.noAnswer), wish: .remind), card: nil)
    ])
    func eachStateHasOneCard(row: AwayCardCase) {
        #expect(AwayCard.of(row.facts) == row.card)
    }

    @Test("Silence has three names, and only the street says away [control:away-name]", arguments: [
        (MissedMac.noAnswer, true, NetworkPathKind?.some(.cellular), MissedMac.awayFromItsWiFi),
        (.noAnswer, true, .wifi, .noAnswerHere),
        (.noAnswer, true, nil, .noAnswerHere),
        (.noAnswer, false, .cellular, .noAnswer),
        (.refused, true, .cellular, .refused),
        (.outOfReach, true, .cellular, .outOfReach)
    ])
    func silenceHasThreeNames(reason: MissedMac, isOnlyLocal: Bool, network: NetworkPathKind?, name: MissedMac) {
        #expect(reason.named(isOnlyLocal: isOnlyLocal, network: network) == name)
    }

    @Test("On cellular, Vetro asks the Mac first, and a Mac on the hotspot is not away [control:away-asks-first]")
    func cellularAsksTheMacFirst() async throws {
        for answers in [false, true] {
            let phone = try await SessionPhone.start(reconnects: answers)
            let store = phone.store
            store.lastNetworkPathSnapshot = street
            #expect(store.macState(of: phone.studio) == .checking)
            #expect(store.awayCard(of: phone.studio) == nil)

            await store.checkMacs()
            #expect(store.macState(of: phone.studio)
                == (answers ? .known(.awake, battery: nil) : .missed(.awayFromItsWiFi)))
            #expect(store.awayCard(of: phone.studio) == (answers ? nil : .away))
        }
    }

    @Test("A tap on a Mac away from its Wi-Fi tries it and then shows the card again [control:away-tap]")
    func tapTriesAndShowsTheCard() async throws {
        let harness = try await SessionEndHarness.make()
        let (store, host) = (harness.store, harness.host)
        await harness.disconnect()
        store.firstScreen.facts = [:]
        store.lastNetworkPathSnapshot = street
        store.setAwayWish(.remind, for: host)

        try await harness.tapRow(failingWith: .requestTimedOut)
        #expect(store.macState(of: host) == .missed(.awayFromItsWiFi))
        #expect(store.awayCard(of: host) == .away)
        #expect(store.endedSession == nil)
        #expect(store.notices(onPageOf: nil).isEmpty)

        store.setAwayWish(.remind, for: host)
        #expect(store.awayCard(of: host) == nil)
        try await harness.tapRow(failingWith: .requestTimedOut)
        #expect(store.awayCard(of: host) == .away)
        store.forgetAnswers(of: street, on: wifi)
        #expect(store.awayCard(of: host) == nil)
    }

    @Test("A Session that ends on the way out has one card and not two [control:away-one-card]")
    func lostSessionHasOneCard() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.lastNetworkPathSnapshot = street
        store.showSessionEnd(.networkFailed, of: phone.studio)
        #expect(store.notices(onPageOf: nil) == [.ended])

        await store.checkMacs()
        #expect(store.awayCard(of: phone.studio) == .away)
        #expect(store.notices(onPageOf: nil).isEmpty)
    }

    @Test("The reminder shows at the Mac, one No ends it, and a new start keeps both [control:away-reminder]")
    func reminderShowsAtTheMac() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        store.setAwayWish(.remind, for: phone.studio)
        store.lastNetworkPathSnapshot = wifi
        await store.checkMacs()
        #expect(store.awayCard(of: phone.studio) == .back)
        #expect(store.awayCard(of: phone.laptop) == nil)

        let next = try await phone.launchedAgain()
        next.store.restoreAwayWishes()
        #expect(next.store.away.wishes[phone.studio.publicKeyHex] == .remind)

        store.setAwayWish(.closed, for: phone.studio)
        #expect(store.awayCard(of: phone.studio) == nil)
        await store.removeHost(phone.studio)
        #expect(phone.defaults.string(forKey: AwayPreference.wishKey + phone.studio.publicKeyHex) == nil)
    }

    @Test("The device gets one offer after its first Session at home, and never in the practice [control:away-offer]")
    func deviceGetsOneOffer() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        await store.checkMacs()
        #expect(store.macToOfferAway == nil)

        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        await store.disconnect(reason: "user disconnected")
        #expect(store.away.hadLocalSession)
        store.touchAndToolbar.hasEndedPractice = false
        #expect(store.macToOfferAway == nil)

        store.touchAndToolbar.hasEndedPractice = true
        #expect(store.macToOfferAway != nil)
        store.setAwayWish(.remind, for: phone.laptop)
        #expect(store.macToOfferAway == nil)
        store.setAwayWish(.closed, for: phone.laptop)
        #expect(store.macToOfferAway != nil)

        store.closeAwayOffer()
        #expect(store.macToOfferAway == nil)
        let next = try await phone.launchedAgain()
        next.store.restoreAwayWishes()
        #expect(next.store.away.isOfferClosed)
        #expect(next.store.away.hadLocalSession)
    }

    @Test("A new Tailscale address in a Session shows the last step, but not in the practice [control:away-in-session]")
    func newAddressShowsTheLastStep() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.touchAndToolbar.hasEndedPractice = true
        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        #expect(store.macToFinishInSession == nil)

        try await store.handleIncomingAddresses(HostAddressList(
            addresses: ["lan://127.0.0.1:9443", "ts://studio.tail1234.ts.net"],
            pausedKinds: [],
            tailscaleNode: HostTailscaleNode(stableNodeID: "nStudio", signerLoginName: "owner@example.com")
        ), token: store.activeSessionToken)
        store.touchAndToolbar.practice = nil
        #expect(store.macToFinishInSession?.publicKeyHex == phone.studio.publicKeyHex)
        #expect(store.openMessages.contains { $0.id.kind == .awayAccess })
        store.touchAndToolbar.practice = FirstPractice()
        #expect(store.macToFinishInSession == nil)
        store.touchAndToolbar.practice = nil

        let mac = try #require(store.macToFinishInSession)
        store.connectThisDevice(to: mac)
        #expect(store.tailnetSignInSheet == .signIn(mac: phone.studio.publicKeyHex))
        #expect(store.macToFinishInSession == nil)
        #expect(phone.shelf.count == 1)
        await phone.stop()
    }

    @Test("At home, Connect opens the Session first, so the Mac can approve [control:away-connect]", arguments: [
        true, false
    ])
    func connectOpensTheSessionFirst(isAtHome: Bool) async throws {
        let phone = try await SessionPhone.start(reconnects: isAtHome)
        let store = phone.store
        await store.checkMacs()
        #expect(store.isHere(phone.studio) == isAtHome)

        store.connectThisDevice(to: phone.studio)
        try await phone.wait("the sign-in") {
            store.tailnetSignInSheet == .signIn(mac: phone.studio.publicKeyHex)
        }
        #expect(store.connectionState.isConnected == isAtHome)
        #expect(phone.shelf.count == (isAtHome ? 1 : 0))
        await phone.stop()
    }

    @Test("The page has one main button for each state [control:away-page]", arguments: [
        (AwayStep.setUpMac, true, AwayPageAction.openMac),
        (.setUpMac, false, .remind),
        (.connectDevice(.signIn), true, .connectDevice),
        (.connectDevice(.signIn), false, .signIn),
        (.connectDevice(.renew), true, .solve(.renew)),
        (.ready, false, .done)
    ])
    func pageHasOneMainButton(step: AwayStep, isHere: Bool, action: AwayPageAction) {
        #expect(AwayPageAction(step: step, isHere: isHere) == action)
    }

    @Test("The page names both ways and says that the Mac must be awake [control:away-page-words]")
    func pageNamesBothWays() async throws {
        let phone = try await SessionPhone.start()
        let words = try await recognizeRenderedLines(
            in: AwayAccessPageView(store: phone.store, host: phone.studio),
            size: CGSize(width: 402, height: 1100),
            style: .light
        ).map(\.text).joined(separator: " ")
        for text in [
            "At home: Wi-Fi", "Away: Tailscale", "Remote Access", "Sign In to Tailscale", "must be awake",
            "Remind Me at the Mac", "Not Now"
        ] {
            #expect(words.contains(text), "\(text) in \(words)")
        }
    }

    @Test("Mac Details shows both ways of a Mac with only a local address [control:away-details]")
    func detailsShowBothWays() async throws {
        let phone = try await SessionPhone.start()
        let words = try await recognizeRenderedLines(
            in: MacDetailsSheetView(store: phone.store, host: phone.studio),
            style: .light
        ).map(\.text).joined(separator: " ")
        for text in ["On the same Wi-Fi", "From anywhere else", "Not set up", "Set Up"] {
            #expect(words.contains(text), "\(text) in \(words)")
        }
    }

    @Test("The sheet says that it works only for a ready way [control:tailnet-sheet-page]", arguments: try [
        (TailnetNodeState.stopped, TailnetReach?.some(.signIn), TailnetSignInPage.signingIn),
        (.awaitingApproval, .awaitingApproval, .solve(.awaitingApproval)),
        (.running(#require(signedInClientStatus().selfNode)), .findingRoute, .checking),
        (.running(#require(signedInClientStatus().selfNode)), .offline, .solve(.offline)),
        (.running(#require(signedInClientStatus().selfNode)), .ready, .done),
        (.running(#require(signedInClientStatus().selfNode)), nil, .done)
    ])
    func sheetSaysThatItWorks(node: TailnetNodeState, reach: TailnetReach?, page: TailnetSignInPage) {
        #expect(TailnetSignInPage(node: node, reach: reach) == page)
    }

    @Test("No text of the app has the word tailnet [control:no-tailnet-word]")
    func noTextSaysTailnet() throws {
        let catalog = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ClientApple/Localizable.xcstrings")
        let texts = try StringCatalogFile.load(from: catalog).strings.flatMap { key, entry in
            [key] + (entry.localizations ?? [:]).values.compactMap(\.stringUnit?.value)
        }
        #expect(!texts.contains { $0.localizedCaseInsensitiveContains("tailnet") })
    }
}
