import Foundation
import Network
import NetworkAdapters
import SwiftUI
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

    @Test("The page names both ways and says that the Mac must be awake [control:away-page-words]")
    func pageNamesBothWays() async throws {
        let phone = try await SessionPhone.start()
        let words = try await recognizeRenderedLines(
            in: AwayAccessPageView(store: phone.store, host: phone.studio, signsIn: false, onSignIn: {}),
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
        let words = try await recognizeRenderedLines(
            in: AwayAccessPageView(store: store, host: mac, signsIn: false, onSignIn: {}),
            size: CGSize(width: 402, height: 1100),
            style: .light
        ).map(\.text).joined(separator: " ")
        #expect(words.contains("No answer") && !words.contains("works now"), "\(words)")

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

    @Test("Mac Details shows each way of a Mac with only a local address [control:away-details]")
    func detailsShowEachWay() async throws {
        let phone = try await SessionPhone.start()
        let words = try await recognizeRenderedLines(
            in: MacDetailsSheetView(store: phone.store, host: phone.studio),
            style: .light
        ).map(\.text).joined(separator: " ")
        for text in ["Ways to Studio Mac", "Wi-Fi", "Tailscale", "Cloudflare", "Not Set Up", "Set Up"] {
            #expect(words.contains(text), "\(text) in \(words)")
        }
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
