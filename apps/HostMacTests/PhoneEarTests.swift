import AppKit
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

final class PhoneOnTheLine: Sendable {
    private struct State {
        var heard: [MacEar] = []
        var isClosed = false
        var isRemoved = false
    }

    private let state = Mutex(State())
    private let words: AsyncStream<PhoneWords>
    private let input: AsyncStream<PhoneWords>.Continuation

    init() {
        (words, input) = AsyncStream.makeStream()
    }

    var heard: [MacEar] {
        state.withLock { $0.heard }
    }

    var isClosed: Bool {
        state.withLock { $0.isClosed }
    }

    var end: MacEar.End? {
        if case let .ended(end) = heard.last { end } else { nil }
    }

    var newest: MacEar.State? {
        heard.compactMap { if case let .state(state) = $0 { state } else { nil } }.last
    }

    func say(_ text: String, sentence: UInt32 = 1, isFinal: Bool = false) throws {
        try input.yield(.hears(HeardWords(sentence: sentence, text: text, isFinal: isFinal)))
    }

    func send(_ message: PhoneWords) {
        input.yield(message)
    }

    func lose() {
        input.finish()
    }

    func remove() {
        state.withLock { $0.isRemoved = true }
    }

    func line(of key: NoisePublicKey = NoisePrivateKey().publicKey) -> HostWordLine {
        HostWordLine(peerPublicKey: key, line: WordLine(
            next: { [words] in
                for await message in words { return message }
                return nil
            },
            send: { [self] message in
                state.withLock { state in
                    if !state.isClosed { state.heard.append(message) }
                }
            },
            close: { [self] last in
                state.withLock { state in
                    guard !state.isClosed else { return }
                    state.isClosed = true
                    if let last { state.heard.append(last) }
                }
                input.finish()
            },
            isAuthorized: { [self] in state.withLock { !$0.isRemoved } }
        ))
    }
}

@MainActor
struct LentMac {
    let mac: HostSessionController
    let phone = PhoneOnTheLine()
    let lending: Task<Void, Never>

    var desktop: DesktopAsk { mac.ask.services.desktop }

    init(_ mac: HostSessionController) {
        self.mac = mac
        let line = phone.line()
        lending = Task { await mac.takeWords(from: line) }
    }

    func stop() async {
        phone.lose()
        await lending.value
        desktop.stopEverything()
        mac.ask.services.panel.close()
    }
}

extension DesktopAskTests {
    func lend(_ mac: HostSessionController, talks: Bool = true) async throws -> LentMac {
        let lent = LentMac(mac)
        try await waitUntil { !lent.phone.heard.isEmpty }
        if talks {
            lent.phone.send(.listens)
            try await waitUntil { lent.desktop.talk.isOn && lent.desktop.talk.ear.phase == .listening }
        }
        return lent
    }

    @Test("A phone talks to Ask with no Session, and Ask stays open [control:phone-keeps-ask]")
    func phoneTalksToAsk() async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let lent = try await lend(mac)
        #expect(lent.phone.newest?.show == .listening && lent.phone.newest?.sentence == 1)
        #expect(mac.activeSessionID == nil && mac.ask.isOn)
        let window = try #require(mac.ask.services.panel.window)
        #expect(window.isVisible && !window.isKeyWindow)
        #expect(lent.desktop.liveHint(on: mac) == "Listening through Your iPhone")
        #expect(lent.desktop.audioInput?.name == "Your iPhone")

        try lent.phone.say("Click Preview")
        try await waitUntil { lent.phone.newest?.sentence == 2 }
        try lent.phone.say("Click Preview", isFinal: true)
        try await waitUntil { lent.desktop.awaitsApproval }
        try await waitUntil { lent.phone.newest?.show == .lookAtMac }
        #expect(windows.pressed.isEmpty)
        #expect(lent.desktop.talk.isOn)
        try lent.phone.say("yes", sentence: 2)
        try await waitUntil { lent.phone.newest?.sentence == 3 }
        try lent.phone.say("yes", sentence: 2, isFinal: true)
        try await waitUntil { lent.desktop.talk.notice == .approveByHand }
        #expect(windows.pressed.isEmpty)
        await lent.stop()
    }

    @Test("Words that came before the next ear are not lost [control:phone-early-words]")
    func earlyWordsStay() async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let lent = try await lend(mac)
        try lent.phone.say("nonsense one")
        try await waitUntil { lent.phone.newest?.sentence == 2 }
        try lent.phone.say("Click Preview", sentence: 2)
        try lent.phone.say("nonsense one", isFinal: true)
        try await waitUntil { lent.phone.newest?.sentence == 3 }
        try lent.phone.say("Click Preview", sentence: 2, isFinal: true)
        try await waitUntil { lent.desktop.awaitsApproval }
        await lent.stop()
    }

    @Test("A stop keeps the sentence after the cut, and it waits for a hand [control:phone-next-sentence]", arguments: [
        true, false
    ])
    func stopKeepsTheNextSentence(hasFinalWords: Bool) async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let lent = try await lend(mac)
        try lent.phone.say("nonsense one")
        try await waitUntil { lent.phone.newest?.sentence == 2 }
        try lent.phone.say("Click Preview", sentence: 2)
        if hasFinalWords {
            try lent.phone.say("nonsense one", isFinal: true)
            try lent.phone.say("Click Preview", sentence: 2, isFinal: true)
        }
        lent.phone.send(.closed(.stopped))
        await lent.lending.value
        try await waitUntil { lent.desktop.awaitsApproval && !lent.desktop.talk.isOn }
        #expect(!lent.desktop.runsUnasked(on: mac) && windows.pressed.isEmpty)
        await lent.stop()
    }

    @Test(
        "After a stop, the next sentence follows the open step and does not replace it [control:phone-next-step]",
        arguments: ["Click Next Page", "Next Page", "um, Next Page."]
    )
    func nextSentenceFollowsTheOpenStep(next: String) async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100)
        ])])
        let lent = try await lend(mac)
        try lent.phone.say("Click Preview")
        try await waitUntil { lent.phone.newest?.sentence == 2 }
        try lent.phone.say(next, sentence: 2)
        try lent.phone.say("Click Preview", isFinal: true)
        try lent.phone.say(next, sentence: 2, isFinal: true)
        lent.phone.send(.closed(.stopped))
        await lent.lending.value
        try await waitUntil { lent.desktop.remaining.count == 1 && !lent.desktop.talk.isOn }
        #expect(lent.desktop.awaitsApproval && lent.desktop.words == "Click Preview", "\(lent.desktop.words)")
        #expect(lent.desktop.remaining.first?.value.hasSuffix("Next Page") == true)
        #expect(windows.pressed.isEmpty)
        await lent.stop()
    }

    @Test("After a stop, a spoken yes adds no step and approves nothing [control:phone-next-yes]")
    func spokenYesAddsNoStep() async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let lent = try await lend(mac)
        try lent.phone.say("Click Preview")
        try await waitUntil { lent.phone.newest?.sentence == 2 }
        try lent.phone.say("go ahead", sentence: 2)
        try lent.phone.say("Click Preview", isFinal: true)
        try lent.phone.say("go ahead", sentence: 2, isFinal: true)
        lent.phone.send(.closed(.stopped))
        await lent.lending.value
        try await waitUntil { lent.desktop.talk.notice == .approveByHand }
        #expect(lent.desktop.awaitsApproval && lent.desktop.remaining.isEmpty && windows.pressed.isEmpty)
        await lent.stop()
    }

    @Test("Words stay the words of the phone when it leaves before Vetro reads them [control:phone-hand-late]")
    func lateWordsWaitForAHand() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        turnsPages()
        let lent = try await lend(mac)
        withObservationTracking { _ = lent.desktop.talk.waiting } onChange: {
            MainActor.assumeIsolated { lent.desktop.phoneLeft("Sam’s iPhone", isFinishing: false, on: mac) }
        }
        try lent.phone.say("Next Page")
        try await waitUntil { lent.phone.newest?.sentence == 2 }
        try lent.phone.say("Next Page", isFinal: true)
        try await waitUntil { !lent.desktop.talk.isOn && lent.desktop.talk.waiting == 0 }
        try await waitUntil { lent.desktop.awaitsApproval || !windows.pressed.isEmpty }
        #expect(windows.pressed.isEmpty, "\(lent.desktop.phase)")
        await lent.stop()
    }

    enum LineEnd: CaseIterable {
        case stop, session, locked, password, viewOnly, askOff

        var told: MacEar.End {
            switch self {
            case .stop, .askOff: .stopped
            case .session: .controlled
            case .locked: .locked
            case .password: .passwordField
            case .viewOnly: .viewOnly
            }
        }
    }

    @Test(
        "Each block and a control Session end the line, also while the phone waits [control:phone-ends]",
        arguments: LineEnd.allCases,
        [true, false]
    )
    func eachBlockEndsTheLine(end: LineEnd, talks: Bool) async throws {
        guard end != .stop && end != .askOff || talks else { return }
        let mac = try makeFreeMac()
        let lent = try await lend(mac, talks: talks)
        switch end {
        case .stop: lent.desktop.stopTalking()
        case .session: mac.activeSessionID = UUID()
        case .locked: power.setScreenLocked(true)
        case .password: power.setSecureEventInputEnabled(true)
        case .viewOnly: mac.isViewOnly = true
        case .askOff: mac.turnAsk(false)
        }
        try await waitUntil { lent.phone.isClosed }
        #expect(lent.phone.end == end.told)
        try lent.phone.say("Click Preview")
        await lent.lending.value
        try await waitUntil { !lent.desktop.talk.isOn }
        #expect(lent.desktop.phase == .idle && windows.pressed.isEmpty)
        #expect(mac.ask.services.phones.ear == nil && lent.desktop.talk.phone == nil)
        mac.activeSessionID = nil
        await lent.stop()
    }

    @Test("With no window in front, the phone does not say that the Mac listens [control:phone-no-window]")
    func noWindowSaysSo() async throws {
        let mac = try makeFreeMac()
        let lent = try await lend(mac)
        front.front = nil
        try await waitUntil { lent.phone.newest?.show == .lookAtMac }
        #expect(!lent.phone.isClosed)
        await lent.stop()
    }

    @Test(
        "A phone that stops or leaves ends the talk, and only a stop keeps the words [control:phone-gone]",
        arguments: [PhoneWords.closed(.stopped), .closed(.left)]
    )
    func phoneGoes(last: PhoneWords) async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let lent = try await lend(mac)
        try lent.phone.say("Click Preview")
        try await waitUntil { lent.desktop.talk.heard == "Click Preview" }
        lent.phone.send(last)
        await lent.lending.value
        try await waitUntil { !lent.desktop.talk.isOn }
        if last == .closed(.stopped) {
            try await waitUntil { lent.desktop.awaitsApproval }
        } else {
            #expect(lent.desktop.talk.notice?.text == "Your iPhone stopped listening.")
            #expect(lent.desktop.phase == .idle)
        }
        #expect(windows.pressed.isEmpty)
        await lent.stop()
    }

    @Test("Words that the Mac took just before it removed the phone do nothing [control:phone-removed]")
    func removedPhoneSaysNothing() async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let lent = try await lend(mac)
        lent.phone.remove()
        try lent.phone.say("Click Preview")
        lent.phone.send(.closed(.stopped))
        await lent.lending.value
        #expect(!lent.desktop.talk.isOn && lent.desktop.talk.phone == nil)
        #expect(lent.desktop.phase == .idle && lent.desktop.words.isEmpty)
        #expect(lent.desktop.talk.notice?.text == "Your iPhone stopped listening.")
        #expect(windows.pressed.isEmpty)
        await lent.stop()
    }

    @Test("With Ask off, one click of a hand lets the phone talk, and no Mac microphone opens [control:phone-consent]")
    func oneClickLetsThePhoneTalk() async throws {
        let mac = try makeMac()
        mac.ask.services.preferences.speech.openInput = { _ in
            Issue.record("The microphone of the Mac opened")
            return FakeDictationBackend()
        }
        let lent = try await lend(mac, talks: false)
        try await waitUntil { lent.phone.newest?.show == .askIsOff }
        let ear = try #require(mac.ask.services.phones.asking)
        #expect(!mac.ask.isOn)
        lent.phone.send(.prepares)
        ear.turnOn(by: DesktopHand(.program), on: mac)
        #expect(!mac.ask.isOn)
        ear.turnOn(by: DesktopHand(.hardware), on: mac)
        #expect(mac.ask.isOn)
        try await waitUntil { lent.phone.newest?.show == .listening }
        lent.phone.send(.listens)
        try await waitUntil { lent.desktop.talk.phone == "Your iPhone" && lent.desktop.talk.isOn }
        #expect(mac.ask.services.phones.asking == nil)
        await lent.stop()
    }

    enum OpenWork: CaseIterable {
        case card, miss, dictation, talk
    }

    @Test("A phone ends no open work of the hand [control:phone-open-work]", arguments: OpenWork.allCases)
    func openWorkStays(work: OpenWork) async throws {
        let mac = try makeFreeMac()
        windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let (desktop, options, backend) = (
            mac.ask.services.desktop, mac.ask.services.preferences, FakeDictationBackend()
        )
        (options.approval, options.speech.openInput) = (.every, { _ in backend })
        switch work {
        case .card:
            desktop.words = "Click Preview"
            await desktop.find(on: mac, trusted: true)
            #expect(desktop.awaitsApproval)
        case .miss:
            desktop.words = "Click Nowhere"
            await desktop.find(on: mac, trusted: true)
            #expect(desktop.canEdit, "\(desktop.phase)")
        case .dictation:
            desktop.beginVoice(on: mac)
            try await waitUntil { desktop.draft.phase == .listening }
            try #require(backend.latestSession).emit(.volatile("Click Pre"))
            try await waitUntil { desktop.draft.partial == "Click Pre" }
        case .talk:
            desktop.beginTalk(on: mac)
            try await waitUntil { desktop.talk.ear.phase == .listening }
            try #require(backend.latestSession).emit(.volatile("Click the"))
            try await waitUntil { desktop.isHearing }
        }
        let lent = LentMac(mac)
        try await waitUntil { !lent.phone.heard.isEmpty }
        lent.phone.send(.listens)
        try await waitUntil { lent.phone.isClosed || desktop.talk.phone != nil }
        #expect(lent.phone.end == .lookAtMac)
        switch work {
        case .card: #expect(desktop.awaitsApproval)
        case .miss: #expect(desktop.canEdit && desktop.words == "Click Nowhere")
        case .dictation: #expect(desktop.draft.isRecording && desktop.draft.partial == "Click Pre")
        case .talk: #expect(desktop.talk.isOn && desktop.talk.ear.partial == "Click the")
        }
        #expect(desktop.talk.notice == .afterStep)
        desktop.draft.clear()
        await lent.stop()
    }

    @Test("A phone keeps the Undo of the last step [control:phone-keeps-undo]")
    func undoStays() async throws {
        let mac = try makeFreeMac()
        defer { windows.state.withLock { $0.afterPress = nil } }
        windows.show([.window("Letter", [.box("Grid", 0).placed(x: 100, y: 100)])])
        windows.state.withLock { state in
            state.afterPress = { [windows] in windows.edit("AXCheckBox") { $0.number = 1 } }
        }
        let desktop = mac.ask.services.desktop
        await desktop.take(utterance: "Turn on Grid", on: mac)
        if desktop.awaitsApproval { await desktop.approveShown(on: mac) }
        #expect(desktop.talk.undoableTurn != nil, "\(desktop.phase)")
        let lent = try await lend(mac)
        #expect(desktop.talk.undoableTurn != nil)
        await lent.stop()
    }

    @Test("Switch to English in the talk of a phone opens no Mac microphone [control:phone-english]")
    func englishOpensNoMacMicrophone() async throws {
        let mac = try makeFreeMac()
        let options = mac.ask.services.preferences
        options.language = "de-DE"
        options.speech.language.availability = { _ in .ready("en-US") }
        let macMicrophone = FakeDictationBackend()
        options.speech.openInput = { _ in macMicrophone }
        let lent = try await lend(mac)
        await lent.desktop.take(.speakEnglish, on: mac)
        try await waitUntil { lent.phone.isClosed }
        try await Task.sleep(for: .milliseconds(150))
        #expect(lent.phone.end == .stopped && options.locale.identifier(.bcp47) == "en-US")
        #expect(!lent.desktop.talk.isOn && macMicrophone.totalStarts == 0)
        await lent.stop()
    }

    @Test("A new speech language ends the talk of a phone with no fault [control:phone-language]")
    func newLanguageEndsTheTalk() async throws {
        let mac = try makeFreeMac()
        let macMicrophone = FakeDictationBackend()
        mac.ask.services.preferences.speech.openInput = { _ in macMicrophone }
        let lent = try await lend(mac)
        lent.desktop.speak(mac.ask.services.preferences.language, on: mac)
        #expect(lent.desktop.talk.phone != nil)
        lent.desktop.speak("de-DE", on: mac)
        try await waitUntil { lent.phone.isClosed }
        #expect(lent.phone.end == .stopped)
        #expect(lent.desktop.talk.notice == nil && macMicrophone.totalStarts == 0)
        await lent.stop()
    }

    @Test("The bar that a phone opened closes with the phone, and another bar stays [control:phone-bar]", arguments: [
        true, false
    ])
    func barClosesWithThePhone(wasOpen: Bool) async throws {
        let mac = try makeMac()
        let panel = mac.ask.services.panel
        panel.close()
        if wasOpen { panel.show(mac, takesKeys: false) }
        let lent = try await lend(mac, talks: false)
        try await waitUntil { mac.ask.services.phones.asking != nil }
        #expect(panel.window != nil)
        lent.phone.send(.closed(.left))
        await lent.lending.value
        #expect((panel.window != nil) == wasOpen)
        await lent.stop()
    }

    @Test("When the Mac sleeps, the talk ends in the same turn and says why [control:phone-sleep]")
    func sleepEndsTheTalk() async throws {
        let mac = try makeFreeMac()
        let lent = try await lend(mac)
        _ = await mac.endActiveSessionForSleep(until: .now + .seconds(1))
        #expect(!lent.desktop.talk.isOn && lent.desktop.talk.phone == nil)
        #expect(lent.desktop.talk.notice == .ended(.closed(.screenLocked)))
        try await waitUntil { lent.phone.end == .locked }
        await lent.stop()
    }

    @Test("Who may talk is one pure decision [control:phone-admission]")
    func admission() {
        typealias Facts = WordLineAdmission.Facts
        let rows: KeyValuePairs<Facts, WordLineAdmission> = [
            Facts(): .open,
            Facts(isAskOn: false): .asks,
            Facts(hasSession: true): .refused(.controlled, nil),
            Facts(isAskOn: false, block: .screenLocked): .refused(.locked, nil),
            Facts(isAskOn: false, block: .passwordField): .refused(.passwordField, nil),
            Facts(isAskOn: false, block: .viewOnly): .refused(.viewOnly, nil),
            Facts(isAskOn: false, block: .accessibilityMissing): .asks,
            Facts(block: .accessibilityMissing): .refused(.lookAtMac, .block(.accessibilityMissing)),
            Facts(block: .sharingStopped): .refused(.lookAtMac, .block(.sharingStopped)),
            Facts(toolWaits: true): .refused(.lookAtMac, .tool),
            Facts(hasOpenWork: true): .refused(.lookAtMac, .work),
            Facts(hasSession: true, block: .screenLocked): .refused(.controlled, nil)
        ]
        for (facts, answer) in rows {
            #expect(WordLineAdmission(facts) == answer, "\(facts)")
        }
    }
}
