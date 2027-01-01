import Foundation
import Network
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

extension AwayAccessTests {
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
        #expect(AwayPageAction(step: .setUpMac, isHere: isHere, isInSession: true) == .stayInSession)
    }

    @Test("The page says that Wi-Fi works only after the Mac answers on it [control:away-page-answer]")
    func pageWaitsForAnAnswer() async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let (store, mac) = (phone.store, phone.studio)
        store.setDiscoveredHostsForTesting([DiscoveredLocalHost(
            serviceName: "Studio Mac",
            domain: "local.",
            hostPublicKeyFingerprint: String(mac.publicKeyHex.prefix(16)),
            port: 47800,
            endpoint: .hostPort(host: "127.0.0.1", port: 47800)
        )])
        #expect(store.isHere(mac) && store.homeWay(of: mac) == .unseen)

        store.noteAnswer(.missed(.noAnswer), of: mac.publicKeyHex, isOld: false)
        #expect(store.homeWay(of: mac) == .silent(.missed(.noAnswerHere)))

        store.setDiscoveredHostsForTesting([])
        store.firstScreen.missedChecks = [:]
        await store.checkMacs()
        #expect(store.homeWay(of: mac) == .works)

        store.firstScreen.facts = [:]
        #expect(store.homeWay(of: mac) == .unseen)
        store.openMac(mac)
        try await phone.wait("the Session") { store.isInSession(with: mac) }
        #expect(store.homeWay(of: mac) == .works)
        await phone.stop()
    }

    @Test("The sheet says that it works only for a ready way [control:tailnet-sheet-page]", arguments: try [
        (TailnetNodeState.stopped, TailnetReach?.some(.signIn), TailnetSignInPage.signingIn),
        (.awaitingApproval, .awaitingApproval, .solve(.awaitingApproval)),
        (.running(#require(signedInClientStatus().selfNode)), .findingRoute, .checking),
        (.running(#require(signedInClientStatus().selfNode)), .offline, .solve(.offline)),
        (.running(#require(signedInClientStatus().selfNode)), .lanOnly, .macIsMissing),
        (.running(#require(signedInClientStatus().selfNode)), .ready, .done),
        (.running(#require(signedInClientStatus().selfNode)), nil, .done)
    ])
    func sheetSaysThatItWorks(node: TailnetNodeState, reach: TailnetReach?, page: TailnetSignInPage) {
        #expect(TailnetSignInPage(node: node, reach: reach) == page)
        if reach == .lanOnly {
            #expect(TailnetSignInPage(node: node, reach: reach, hasCloudflare: true) == .done)
        }
    }
}
