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
        #expect(store.firstScreen.missedChecks[host.publicKeyHex]?.isOver(at: store.clock()) == false)
        store.makeEachCheckDue()
        #expect(store.firstScreen.missedChecks[host.publicKeyHex]?.isOver(at: store.clock()) == true)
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

        store.failoverStatus = .exhausted
        store.setAwayWish(.remind, for: phone.studio)
        #expect(store.awayCard(of: phone.studio) == nil)
        #expect(store.notices(onPageOf: nil).isEmpty)
        #expect(store.endedSession == nil)
        #expect(store.failoverStatus == .idle)
    }

    @Test("A refused local network is no cause on cellular [control:away-network-card]", arguments: [true, false])
    func refusedNetworkIsNoCauseOnCellular(isOnCellular: Bool) async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        let script = NearbyScript()
        store.nearby.events = script.events
        store.nearby.beat = .milliseconds(10)
        store.askForLocalNetwork()
        try await phone.wait("the search") { script.count == 1 }
        script.send(.access(isAllowed: false))
        try await phone.wait("the refusal") { store.nearby.access == .refused }
        store.lastNetworkPathSnapshot = isOnCellular ? street : wifi
        await store.checkMacs()
        #expect(store.notices(onPageOf: nil).contains(.localNetworkOff) == !isOnCellular)
    }

    @Test("An answer through a VPN is no return to the Mac [control:away-vpn]")
    func answerThroughAVPNIsNoReturn() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        store.setAwayWish(.remind, for: phone.studio)
        store.noteLocalSessionEnd()
        store.touchAndToolbar.hasEndedPractice = true
        store.lastNetworkPathSnapshot = street
        await store.checkMacs()
        #expect(store.isHere(phone.studio))
        #expect(store.awayCard(of: phone.studio) == nil)
        #expect(store.macToOfferAway == nil)
        store.lastNetworkPathSnapshot = wifi
        #expect(store.awayCard(of: phone.studio) == .back)
    }

    @Test("A Mac with an own Cloudflare address needs no offer [control:away-offer-cloudflare]")
    func cloudflareMacNeedsNoOffer() async throws {
        let phone = try await SessionPhone.start()
        let endpoints = ["lan://127.0.0.1:9443", "ts://studio.tail1234.ts.net", "cf://mac.example.com"]
        let mac = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: phone.studio.publicKeyHex,
            endpoints: endpoints,
            pairedAtUnixSeconds: 1,
            lastConnectedAtUnixSeconds: nil
        )
        #expect(phone.store.awayStep(of: mac).isOffered)
        #expect(!phone.store.offersAway(mac))
        #expect(phone.store.offersAway(phone.studio))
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

        store.setAwayWish(.closed, for: phone.studio)
        #expect(store.macToOfferAway == nil)
        store.setAwayWish(.none, for: phone.studio)
        #expect(store.macToOfferAway != nil)

        store.touchAndToolbar.hasEndedPractice = false
        store.away.couldOnlyWatch = true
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
        try await #require(phone.shelf.last).enqueueInbound(.control(.setInputEnabled(false)))
        try await phone.wait("View-Only") { !store.connectionState.isHostInputEnabled }
        #expect(store.macToFinishInSession?.publicKeyHex == phone.studio.publicKeyHex)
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
        store.openTailnetSignIn(.renew)
        #expect(store.tailnetSignInSheet == .renew && phone.shelf.last == nil)
        store.tailnetSignInSheet = nil
        store.openTailnetSignIn(.signIn(mac: nil))
        #expect(store.tailnetSignInSheet == .signIn(mac: nil) && phone.shelf.last == nil)
        store.tailnetSignInSheet = nil

        store.openTailnetSignIn(.signIn(mac: phone.studio.publicKeyHex))
        try await phone.wait("the sign-in") {
            store.tailnetSignInSheet == .signIn(mac: phone.studio.publicKeyHex)
        }
        #expect(store.connectionState.isConnected == isAtHome)
        #expect(phone.shelf.count == (isAtHome ? 1 : 0))
        await phone.stop()
    }

    @Test("A Mac that is near but silent opens the sign-in and not the same try [control:away-silent-mac]")
    func silentMacOpensTheSignIn() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        await store.checkMacs()
        #expect(store.isHere(phone.studio))
        store.firstScreen.facts[phone.studio.publicKeyHex] = nil
        store.noteAnswer(.missed(.noAnswer), of: phone.studio.publicKeyHex, isOld: false)
        #expect(store.macState(of: phone.studio).isOutOfTouch && store.isHere(phone.studio))

        store.openTailnetSignIn(.signIn(mac: phone.studio.publicKeyHex))
        #expect(store.tailnetSignInSheet == .signIn(mac: phone.studio.publicKeyHex))
        #expect(store.pendingConnectAttempt == nil && phone.shelf.last == nil)
        await phone.stop()
    }
}
