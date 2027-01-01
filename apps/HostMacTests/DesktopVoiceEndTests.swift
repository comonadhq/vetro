import AVFAudio
import Commander
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Each end of listening says why", .serialized, .timeLimit(.minutes(1)))
struct DesktopVoiceEndTests {
    private let suite = DesktopAskTests()
    private let backend = FakeDictationBackend()

    private func makeMac(_ listening: DesktopPreferences.Listening = .conversation) throws -> HostSessionController {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        options.listening = listening
        options.speech.openInput = { [backend] _ in backend }
        return mac
    }

    private func listen(on mac: HostSessionController) async throws {
        let desktop = mac.ask.services.desktop
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { [desktop.talk.ear, desktop.draft].contains { $0.phase == .listening } }
    }

    private func feedZeros(_ seconds: Int, into input: MacAudioInput?) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
        buffer.frameLength = buffer.frameCapacity
        try #require(buffer.floatChannelData?[0]).update(repeating: 0, count: 16000)
        for _ in 0 ..< seconds { input?.prepareForSpeech(buffer) }
    }

    @Test("45 quiet seconds end the talk with a reason and one button [control:desktop-end-quiet]")
    func quiet() async throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        #expect(DesktopTalk.longestQuiet == .seconds(45))
        try await listen(on: mac)
        desktop.talk.lastHeard = .now - .seconds(46)
        try await suite.waitUntil { !desktop.talk.isOn }
        let line = try #require(desktop.noticeLine(on: mac))
        #expect(line.text == "Vetro stopped listening after 45 quiet seconds.")
        #expect(line.ways == [.talk("Talk Again")])
        await desktop.take(.talk("Talk Again"), on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.notice == nil)
    }

    @Test(
        "A microphone with no signal ends after 15 seconds and names the device [control:desktop-end-silent]",
        arguments: [DesktopPreferences.Listening.conversation, .tap]
    )
    func silent(_ listening: DesktopPreferences.Listening) async throws {
        let mac = try makeMac(listening)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        try await listen(on: mac)
        let device = try #require(desktop.audioInput?.name)
        try feedZeros(10, into: desktop.audioInput)
        try await Task.sleep(for: .milliseconds(50))
        #expect(desktop.isListening && desktop.talk.notice == nil)
        try feedZeros(6, into: desktop.audioInput)
        try await suite.waitUntil { !desktop.isListening }
        let line = try #require(desktop.noticeLine(on: mac))
        #expect(line.text == "Vetro hears nothing from \(device). Is it muted?")
        #expect(line.ways.map(\.title) == ["Choose Microphone", "Open Sound Settings"])
    }

    @Test("An iPhone with no signal gets the steps for an iPhone [control:desktop-end-iphone]")
    func silentPhone() {
        let line = DesktopVoiceEnd.silent(device: "Kitchen iPhone", isPhone: true).line
        #expect(line.text == "Your iPhone isn’t sending sound. Lock it and keep it still.")
        #expect(line.ways == [.talk("Try Again")])
    }

    enum Closing: CaseIterable { case lock, password }

    @Test(
        "A lock and a password field say why, and keep no words [control:desktop-end-closed]",
        arguments: Closing.allCases, [DesktopPreferences.Listening.conversation, .tap]
    )
    func closed(_ closing: Closing, listening: DesktopPreferences.Listening) async throws {
        let mac = try makeMac(listening)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        await desktop.take(utterance: "Click Preview", on: mac)
        desktop.reset()
        try await listen(on: mac)
        let session = try #require(backend.latestSession)
        session.emit(.volatile("private words"))
        try await suite.waitUntil { !(desktop.talk.ear.partial + desktop.draft.partial).isEmpty }
        switch closing {
        case .lock: suite.power.setScreenLocked(true)
        case .password: suite.power.setSecureEventInputEnabled(true)
        }
        try await suite.waitUntil { !desktop.isListening }
        for _ in 0 ..< 3 { _ = desktop.refreshDraft(on: mac) }
        #expect(desktop.noticeLine(on: mac)?.text == (closing == .lock
                ? "Vetro stopped listening when this Mac locked."
                : "Vetro stopped listening when a password field opened."))
        #expect(desktop.words.isEmpty && desktop.talk.conversation.turns.isEmpty)
        #expect(desktop.noticeLine(on: mac)?.ways.isEmpty == true)
        suite.power.setScreenLocked(false)
        suite.power.setSecureEventInputEnabled(false)
        _ = desktop.refreshDraft(on: mac)
        #expect(desktop.noticeLine(on: mac)?.ways == [.talk("Talk Again")])
    }

    @Test("A change of the app in the middle of a sentence asks for it again [control:desktop-end-app]")
    func changedApp() async throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        try await listen(on: mac)
        let first = try #require(backend.latestSession)
        first.emit(.volatile("Click"))
        try await suite.waitUntil { desktop.talk.heard == "Click" }
        suite.front.front = try FrontApp(
            processID: 77,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.other"), name: "Other"),
            opensWebPages: false
        )
        try await suite.waitUntil { backend.latestSession !== first && desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.isOn && desktop.talk.heard.isEmpty)
        #expect(desktop.phase == .idle && suite.windows.pressed.isEmpty)
        #expect(desktop.noticeLine(on: mac)?.text == "The app changed. Say it again.")
        try #require(backend.latestSession).emit(.volatile("Click"))
        try await suite.waitUntil { desktop.talk.notice == nil }
    }

    @Test("A change of the app while a sentence ends asks for it again [control:desktop-end-late]")
    func changedAppAtTheEnd() async throws {
        let mac = try makeMac()
        mac.ask.services.preferences.pointing = true
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now) }
        try await listen(on: mac)
        let first = try #require(backend.latestSession)
        first.holdFinish()
        first.emit(.finalized("Click this"))
        try await suite.skipPause(after: "Click this", in: desktop)
        try await suite.waitUntil { desktop.talk.ear.phase == .finishing }
        #expect(desktop.talk.frozenTarget != nil)
        suite.front.front = try FrontApp(
            processID: 77,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.other"), name: "Other"),
            opensWebPages: false
        )
        first.releaseFinish()
        try await suite.waitUntil { backend.latestSession !== first && desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.notice == .sayAgain && desktop.talk.frozenTarget == nil && desktop.phase == .idle)
    }

    @Test("Dictation says that the app changed [control:desktop-end-dictation]", arguments: [
        DesktopPreferences.Listening.tap, .wake
    ])
    func changedAppInDictation(_ listening: DesktopPreferences.Listening) async throws {
        let mac = try makeMac(listening)
        let desktop = mac.ask.services.desktop
        try await listen(on: mac)
        suite.front.front = nil
        try await suite.waitUntil { !desktop.isListening }
        try await suite.waitUntil { desktop.talk.notice == .ended(.changedApp) }
    }

    @Test("Dictation says that its time is up [control:desktop-end-time]", arguments: [
        DesktopPreferences.Listening.tap, .wake
    ])
    func timeUp(_ listening: DesktopPreferences.Listening) async throws {
        let mac = try makeMac(listening)
        let desktop = mac.ask.services.desktop
        #expect(desktop.talk.longestDictation == .seconds(120))
        desktop.talk.longestDictation = .milliseconds(150)
        try await listen(on: mac)
        try await suite.waitUntil { !desktop.isListening && desktop.talk.notice != nil }
        #expect(desktop.talk.notice == .ended(listening == .wake ? .wakeTime : .timeUp))
    }

    enum Closer: CaseIterable { case close, opening, explore }

    @Test(
        "Close, a new opening and a new request remove an old reason [control:desktop-end-old]",
        arguments: Closer.allCases
    )
    func oldReason(_ closer: Closer) async throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        let panel = mac.ask.services.panel
        panel.show(mac)
        defer { mac.ask.services.closeDesktop() }
        desktop.talk.notice = .fault(.microphoneFailed)
        switch closer {
        case .close: panel.close()
        case .opening: panel.show(mac)
        case .explore:
            desktop.mode = .explore
            await desktop.find(on: mac)
        }
        #expect(desktop.talk.notice == nil)
    }

    @Test("An open settings page keeps the bar open, and a closed bar forgets it [control:desktop-end-page]")
    func closedPage() throws {
        let mac = try makeMac()
        let panel = mac.ask.services.panel
        defer { mac.ask.services.closeDesktop() }
        panel.show(mac)
        #expect(!panel.bar.isInUse)
        panel.bar.page = .microphone
        #expect(panel.bar.isInUse)
        panel.close()
        #expect(panel.bar.page == nil)
    }

    @Test("A click ends the talk also when the speech engine never answers [control:desktop-end-stalled]")
    func stalledEngine() async throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        try await listen(on: mac)
        let session = try #require(backend.latestSession)
        session.holdFinish()
        session.emit(.finalized("Click Preview"))
        try await suite.skipPause(after: "Click Preview", in: desktop)
        try await suite.waitUntil { desktop.talk.ear.phase == .finishing }
        await desktop.pressMicrophone(on: mac)
        #expect(desktop.talk.isOn && session.cancelledCount == 0)
        let began = try #require(desktop.talk.closingSince)
        desktop.talk.closingSince = began - DesktopTalk.longestFinish
        try await suite.waitUntil { !desktop.talk.isOn && session.cancelledCount == 1 }
        #expect(!desktop.isListening && desktop.phase == .idle)
    }

    @Test(
        "While Vetro reads a sentence, only a phone still has an open microphone [control:desktop-mic-closed]",
        arguments: [true, false]
    )
    func closedMicrophone(byPhone: Bool) async throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        defer {
            desktop.endTalk()
            desktop.reset()
        }
        if byPhone { desktop.talk.hearPhone("Sam’s iPhone") }
        desktop.beginTalk(on: mac) { [backend] _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(desktop.microphone == .open)
        let session = try #require(backend.latestSession)
        session.holdFinish()
        session.emit(.finalized("Click Preview"))
        try await suite.skipPause(after: "Click Preview", in: desktop)
        try await suite.waitUntil { desktop.talk.ear.phase == .finishing }
        try await Task.sleep(for: .milliseconds(40))
        #expect(desktop.talk.isOn && desktop.stage == .thinking)
        #expect(desktop.microphone == (byPhone ? .open : .waiting))
        #expect(mac.ask.services.hasOpenMicrophone == byPhone)
        session.releaseFinish()
        try await suite.waitUntil { desktop.awaitsApproval }
    }

    @Test("Between two sentences the card stays at Listening [control:desktop-talk-between]")
    func betweenSentences() async throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        await desktop.pressMicrophone(on: mac)
        #expect(desktop.stage == .starting && desktop.microphone == .waiting)
        try await suite.waitUntil { desktop.stage == .listening }
        let first = try #require(backend.latestSession)
        backend.suspendNextStartDuringPreparation()
        first.emit(.finalized("Click Preview"))
        try await suite.skipPause(after: "Click Preview", in: desktop)
        await backend.waitUntilPreparationEntered()
        desktop.reset()
        #expect(desktop.talk.ear.phase == .preparing && desktop.stage == .listening)
        #expect(desktop.microphone == .waiting)
        backend.resumePreparation()
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
    }
}
