import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

private struct PageRow {
    let phase: LentMicrophone.Phase
    let title: String
    let action: MicrophonePage.Action

    init(_ phase: LentMicrophone.Phase, _ title: String, _ action: MicrophonePage.Action) {
        (self.phase, self.title, self.action) = (phase, title, action)
    }
}

@MainActor
@Suite("The iPhone is the microphone of the Mac")
struct LentMicrophoneTests {
    @Test("The Mac answers first, then iOS asks, then the microphone opens [control:lend-order]")
    func orderOfTheStart() async throws {
        let phone = try await LendingPhone.start()
        phone.backend.holdMicrophoneQuestion()
        phone.lend()
        try await phone.wait(for: .dialing)
        try phone.line.show(.askIsOff)
        try await phone.wait(for: .askIsOff)
        #expect(!phone.backend.isMicrophoneQuestionShown)
        try phone.line.show(.listening)
        try await phone.phone.wait("the question") { phone.backend.isMicrophoneQuestionShown }
        #expect(phone.microphone.phase == .starting)
        #expect(phone.ear.opened.isEmpty)
        phone.backend.answerMicrophoneQuestion(.granted)
        try await phone.wait(for: .listening(.listening))
        #expect(phone.line.log == ["dial", "prepares", "microphone opens", "listens"])
        #expect(phone.ear.opened == ["en-US"])
        phone.microphone.stop()
        try await phone.waitForTheEnd()
    }

    @Test("A Mac that refuses costs no question of iOS and no microphone [control:lend-refused]", arguments: [
        WordLineAnswer.Refusal.busy, .hostTooOld, .noLocalWay, .noAnswer, .removedFromHost, .otherVersion(12)
    ])
    func refusalAsksNothing(refusal: WordLineAnswer.Refusal) async throws {
        let phone = try await LendingPhone.start(answer: refusal)
        phone.backend.holdMicrophoneQuestion()
        phone.lend()
        try await phone.wait(for: .ended(.refused(refusal)))
        #expect(!phone.backend.isMicrophoneQuestionShown)
        #expect(phone.ear.opened.isEmpty)
        #expect(!phone.microphone.isRunning)

        let blocked = try await LendingPhone.start()
        blocked.lend()
        blocked.line.say(.ended(.passwordField))
        try await blocked.wait(for: .ended(.mac(.passwordField)))
        #expect(blocked.ear.opened.isEmpty)
        try await blocked.waitForTheEnd()
    }

    @Test("With no plan, the phone dials no Mac [control:lend-plan]")
    func planComesFirst() async throws {
        let phone = try await LendingPhone.start(hasPlan: false)
        phone.lend()
        try await phone.phone.wait("the payment page") { phone.store.isPlanPagePresented }
        try await phone.wait(for: .off)
        #expect(phone.line.log.isEmpty)
    }

    @Test("Words go to the Mac, and a cut of the Mac starts the next sentence [control:lend-words]")
    func wordsGoToTheMac() async throws {
        let phone = try await LendingPhone.start()
        try await phone.listen()
        try phone.ear.hear("Open Notes")
        try await phone.phone.wait("the words") { phone.microphone.words == "Open Notes" }
        try phone.line.show(.working, sentence: 2)
        try await phone.wait(for: .listening(.working))
        #expect(phone.ear.cuts == [2])
        #expect(phone.microphone.words.isEmpty)
        try phone.ear.hear("Open Notes", isFinal: true)
        try phone.ear.hear("put it left", sentence: 2)
        try await phone.phone.wait("the next words") { phone.microphone.words == "put it left" }
        #expect(try phone.line.sent == [
            .prepares, .listens,
            .hears(HeardWords(sentence: 1, text: "Open Notes", isFinal: false)),
            .hears(HeardWords(sentence: 1, text: "Open Notes", isFinal: true)),
            .hears(HeardWords(sentence: 2, text: "put it left", isFinal: false))
        ])
        phone.microphone.stop()
        try await phone.waitForTheEnd()
    }

    @Test("After App Lock, the page stays closed and no microphone opens by itself [control:lend-after-lock]")
    func lockEndsThePage() async throws {
        let phone = try await LendingPhone.start()
        let store = phone.store
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let root = UIHostingController(rootView: WorkspaceRootView(store: store, observesHardwareInput: false))
            window.rootViewController = root
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            store.openPage = .macDetailsPage(phone.phone.studio, .microphone)
            try phone.line.show(.listening)
            try await phone.wait(for: .listening(.listening))
            #expect(store.faceIDLockController.enableLock())
            await store.handleScenePhaseChange(.background)
            try await waitForClientCondition(timeout: .seconds(8), label: "no page behind the lock") {
                root.presentedViewController == nil
            }
            await store.handleScenePhaseChange(.active)
            try await waitForClientCondition(label: "the unlock") {
                if store.faceIDLockController.isLocked { await store.unlockWithFaceID() } else { true }
            }
            try await Task.sleep(for: .milliseconds(800))
            #expect(store.openPage == nil && root.presentedViewController == nil)
            #expect(phone.line.log.count { $0 == "dial" } == 1)
            #expect(phone.ear.opened.count == 1)
        }
    }

    enum Ending: CaseIterable {
        case background, inactive, macStops, lost, call, connect
    }

    @Test("Each end closes the microphone before the line, one time [control:lend-ends]", arguments: Ending.allCases)
    func eachEndClosesTheMicrophone(ending: Ending) async throws {
        let phone = try await LendingPhone.start()
        try await phone.listen()
        let (expected, news): (LentMicrophone.Phase, PhoneWords?) = switch ending {
        case .background, .inactive: (.ended(.voice(.ended(.backgrounded))), .closed(.left))
        case .macStops: (.ended(.mac(.stopped)), nil)
        case .lost: (.ended(.lost), nil)
        case .call: (.ended(.voice(.ended(.microphoneTaken))), .closed(.noMicrophone))
        case .connect: (.off, .closed(.stopped))
        }
        switch ending {
        case .background: await phone.store.handleScenePhaseChange(.background)
        case .inactive: await phone.store.handleScenePhaseChange(.inactive)
        case .macStops: phone.line.say(.ended(.stopped))
        case .lost: phone.line.lose()
        case .call: phone.ear.lose(.microphoneTaken)
        case .connect: phone.store.openMac(phone.phone.studio)
        }
        try await phone.wait(for: expected)
        try await phone.waitForTheEnd()
        #expect(phone.line.log.suffix(2) == ["microphone closes", "line closes"])
        #expect(phone.line.log.count { $0 == "microphone closes" } == 1)
        #expect(phone.line.sent.last { if case .closed = $0 { true } else { false } } == news)
        #expect(!phone.store.screenHolds.contains(.microphone))
        await phone.phone.stop()
    }

    @Test("Stop sends the last words, and nothing starts again by itself [control:lend-stop]")
    func stopSendsTheLastWords() async throws {
        let phone = try await LendingPhone.start()
        try await phone.listen()
        #expect(phone.store.screenHolds.contains(.microphone))
        let last = try HeardWords(sentence: 1, text: "Open Notes", isFinal: true)
        phone.ear.holdLastWords(last)
        phone.microphone.stop()
        #expect(phone.microphone.phase == .off)
        try await phone.waitForTheEnd()
        #expect(phone.line.sent.suffix(2) == [.hears(last), .closed(.stopped)])
        await phone.store.handleScenePhaseChange(.background)
        await phone.store.handleScenePhaseChange(.active)
        #expect(phone.microphone.phase == .off)
        #expect(phone.ear.opened.count == 1)
    }

    @Test("45 quiet seconds end it, and a repeat of the Mac holds nothing open [control:lend-quiet]")
    func quietEndsIt() async throws {
        let phone = try await LendingPhone.start()
        try await phone.listen()
        await phone.clock.waitForSleeps(1)
        phone.clock.advance(by: .seconds(30))
        try phone.line.show(.listening)
        try phone.line.show(.listening)
        try phone.ear.hear("Open")
        try await phone.phone.wait("the words") { phone.microphone.words == "Open" }
        phone.clock.advance(by: .seconds(30))
        #expect(phone.microphone.phase == .listening(.listening))
        for _ in 1 ... 3 { try phone.line.show(.listening) }
        try await Task.sleep(for: .milliseconds(30))
        phone.clock.advance(by: .seconds(15))
        try await phone.wait(for: .ended(.voice(.ended(.quiet))))
        try await phone.waitForTheEnd()
        #expect(phone.line.sent.last == .closed(.quiet))
    }

    @Test("Work on the Mac is not quiet, and a Mac with Ask off gets one minute [control:lend-waits]")
    func workIsNotQuiet() async throws {
        let phone = try await LendingPhone.start()
        try await phone.listen()
        try phone.line.show(.working)
        try await phone.wait(for: .listening(.working))
        phone.clock.advance(by: .seconds(300))
        try await Task.sleep(for: .milliseconds(30))
        #expect(phone.microphone.phase == .listening(.working))
        phone.microphone.stop()

        let waiting = try await LendingPhone.start()
        waiting.lend()
        try waiting.line.show(.askIsOff)
        try await waiting.wait(for: .askIsOff)
        await waiting.clock.waitForSleeps(1)
        waiting.clock.advance(by: .seconds(59))
        #expect(waiting.microphone.phase == .askIsOff)
        waiting.clock.advance(by: .seconds(1))
        try await waiting.wait(for: .ended(.askStayedOff))
        try await waiting.waitForTheEnd()
        #expect(waiting.ear.opened.isEmpty)
    }

    @Test("A refused microphone and a missing speech file say what to do [control:lend-speech]")
    func missingPartsSaySo() async throws {
        let refused = try await LendingPhone.start()
        refused.backend.setPermission(.microphoneDenied)
        refused.lend()
        try refused.line.show(.listening)
        try await refused.wait(for: .ended(.voice(.permissionDenied)))
        #expect(MicrophonePage(refused.microphone.phase, on: "Studio Mac").action == .allowInSettings)

        let german = try await LendingPhone.start()
        german.lend()
        try german.line.show(.listening, language: "de-DE")
        try await german.wait(for: .ended(.voice(.needsDownload("de-DE"))))
        #expect(MicrophonePage(german.microphone.phase, on: "Studio Mac").action == .download("de-DE"))
        #expect(german.ear.opened.isEmpty)
        #expect(!german.microphone.speaksEnglish)
    }

    @Test("Each state has its sentence and one button [control:lend-texts]")
    func pageTexts() {
        let rows: [PageRow] = [
            PageRow(.dialing, "Connecting to Studio Mac…", .cancel),
            PageRow(.askIsOff, "Ask Vetro is off. Click Turn On and Talk on Studio Mac.", .cancel),
            PageRow(.listening(.listening), "Listening for Studio Mac.", .stop),
            PageRow(.listening(.working), "Studio Mac is working on it.", .stop),
            PageRow(.listening(.lookAtMac), "Look at Studio Mac. It needs your hand.", .stop),
            PageRow(.ended(.voice(.ended(.quiet))), "Stopped after 45 quiet seconds.", .talkAgain),
            PageRow(.ended(.voice(.ended(.backgrounded))), "You left Vetro, so it stopped listening.", .talkAgain),
            PageRow(.ended(.mac(.stopped)), "Studio Mac stopped listening.", .talkAgain),
            PageRow(.ended(.mac(.quiet)), "Stopped after 45 quiet seconds.", .talkAgain),
            PageRow(.ended(.mac(.locked)), "Studio Mac is locked. Unlock it, then talk.", .talkAgain),
            PageRow(
                .ended(.mac(.passwordField)),
                "Studio Mac shows a password field. Close it, then talk.",
                .talkAgain
            ),
            PageRow(.ended(.mac(.viewOnly)), "View-Only is on. Turn it off on Studio Mac, then talk.", .talkAgain),
            PageRow(.ended(.mac(.controlled)), "Another device controls Studio Mac now.", .talkAgain),
            PageRow(.ended(.mac(.lookAtMac)), "Studio Mac can’t listen now. Its screen says why.", .talkAgain),
            PageRow(.ended(.refused(.busy)), "Another iPhone or iPad is the microphone of Studio Mac now.", .talkAgain),
            PageRow(.ended(.refused(.noLocalWay)), "Use the Wi-Fi of Studio Mac, or turn on Tailscale.", .talkAgain),
            PageRow(.ended(.refused(.hostTooOld)), "Update Vetro for Mac to use this.", .done),
            PageRow(
                .ended(.askStayedOff),
                "Ask Vetro is still off. Tap Talk Again, then click Turn On and Talk on Studio Mac.",
                .talkAgain
            ),
            PageRow(.ended(.lost), "Studio Mac does not answer. The microphone is off.", .talkAgain),
            PageRow(
                .ended(.voice(.permissionDenied)),
                "Vetro can’t hear you. Allow Microphone in Settings.",
                .allowInSettings
            )
        ]
        for row in rows {
            let page = MicrophonePage(row.phase, on: "Studio Mac")
            #expect(String(localized: page.title) == row.title)
            #expect(page.action == row.action, "\(row.title)")
        }
        let english = MicrophonePage(.listening(.listening), on: "Studio Mac")
        #expect(english.hint.map { String(localized: $0) } == "Try “Open Notes”.")
        let other = MicrophonePage(.listening(.listening), on: "Studio Mac", speaksEnglish: false)
        #expect(other.hint.map { String(localized: $0) } == "Say the name of a button on Studio Mac.")
    }

    @Test("The row is on the card of a Mac and in the search, and not during a Session [control:lend-row]")
    func rowIsOnTheCard() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        #expect(store.canLendMicrophone(to: phone.studio))
        let card = LobbyMacCard(
            store: store,
            host: phone.studio,
            isReconnecting: false,
            onOpen: { _ in },
            onOpenDetails: {},
            onOpenTailnetSignIn: { _ in }
        )
        let words = try await recognizeRenderedLines(in: card, style: .light).map(\.text).joined(separator: " ")
        #expect(words.contains("Use as Microphone"), "\(words)")
        let found = FunctionResults(query: "microphone", macs: store.pairedHosts, facts: store.functionFacts)
        #expect(found.now.contains { $0.function == .useAsMicrophone && $0.hits.count == 2 })

        store.openMac(phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        #expect(!store.canLendMicrophone(to: phone.studio))
        await phone.stop()
    }

    @Test("A tap just after the return to Vetro waits for Tailscale [control:lend-tailscale]")
    func tapWaitsForTailscale() async throws {
        let driver = RecordingTailnetNodeDriver(savedStatus: TailnetNodeStatus(
            backendState: .starting,
            signInURL: nil,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        ))
        let phone = try await SessionPhone.start(
            doubles: SessionPhoneDoubles(clientTailnet: makeTestClientTailnet(driver: driver))
        )
        let store = phone.store
        _ = try store.identityStore.loadOrCreateStaticKey()
        store.isRemoteAccessOn = true
        store.tailnetSettings.setHasStoredSignIn(true)
        store.enqueueTailnetPolicy()
        let away = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: phone.studio.publicKeyHex,
            endpoints: ["ts://studio-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let answer = Task { await store.openWordLine(to: away) }
        try await phone.wait("the node starts") { await driver.calls.contains(.start) }
        try await Task.sleep(for: .milliseconds(300))
        try await driver.report(signedInClientStatus())
        _ = await answer.value
        #expect(try await driver.calls.contains(.openPacketPath(TailnetStableNodeID(validating: "nStudio1CNTRL"))))
        await phone.stop()
    }
}
