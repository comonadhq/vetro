import ApplicationServices
import AVFAudio
import Commander
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
private final class BargeInSpeechDouble: AnswerSpeech {
    private(set) var isSpeaking = false
    private(set) var stopCount = 0

    func read(_: String) {
        isSpeaking = true
    }

    func stop() {
        isSpeaking = false
        stopCount += 1
    }
}

@MainActor
@Suite("Desktop barge-in, route recovery and microphone health", .serialized, .timeLimit(.minutes(1)))
struct DesktopBargeInAndMicTests {
    private let suite = DesktopAskTests()

    private func makePCMBuffer(frames: AVAudioFrameCount, value: Float) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let channel = try #require(buffer.floatChannelData?[0])
        for index in 0 ..< Int(frames) {
            channel[index] = value
        }
        return buffer
    }

    @Test("Microphone stays live during speech, ignores echo and stops immediately on stop [prop:voice-echo-barge-in]")
    func echoIgnoredAndStopInterrupts() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let voice = BargeInSpeechDouble()
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }

        desktop.beginSpeaking("The Preview button is at the top of this window.", using: voice)
        #expect(desktop.readingAnswer && voice.isSpeaking)

        let session = try #require(backend.latestSession)
        session.emit(.volatile("The"))
        try await Task.sleep(for: .milliseconds(40))
        #expect(desktop.readingAnswer && voice.isSpeaking)
        session.emit(.volatile("The Preview button is at the top"))
        try await Task.sleep(for: .milliseconds(40))
        #expect(desktop.readingAnswer && voice.isSpeaking)
        #expect(desktop.talk.heard.isEmpty && desktop.phase == .idle)

        session.emit(.volatile("Stop"))
        try await suite.waitUntil { !desktop.readingAnswer && !voice.isSpeaking }
        #expect(voice.stopCount >= 1)
        #expect(desktop.talk.isOn)
        #expect(suite.windows.pressed.isEmpty)
    }

    @Test("A fresh partial command interrupts speech immediately via volatile stream with zero approvals")
    func freshVolatileCommandInterruptsSpeech() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let voice = BargeInSpeechDouble()
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }

        desktop.beginSpeaking("Vetro read two headings in this document.", using: voice)
        #expect(desktop.readingAnswer)

        let session = try #require(backend.latestSession)
        session.emit(.volatile("Click Preview"))
        try await suite.waitUntil { !desktop.readingAnswer && !voice.isSpeaking }
        session.emit(.finalized("Click Preview"))
        try await suite.skipPause(after: "Click Preview", in: desktop)
        try await suite.waitUntil {
            guard case let .review(control, .press, .exactName) = desktop.phase else { return false }
            return control.name == "Preview"
        }
        #expect(suite.windows.pressed.isEmpty)
    }

    @Test("A finalized tail echo arriving just after speech stops is permanently consumed")
    func tailEchoNeverFiresAfterExpiry() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        let voice = BargeInSpeechDouble()
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }

        desktop.beginSpeaking("I found the Preview button near the top of this window.", using: voice)
        let session = try #require(backend.latestSession)
        session.emit(.volatile("top"))
        try await Task.sleep(for: .milliseconds(40))
        #expect(desktop.readingAnswer && desktop.talk.ear.partial.isEmpty && desktop.talk.heard.isEmpty)

        desktop.stopSpeaking()
        #expect(!desktop.readingAnswer)
        desktop.talk.recentSpeech = SpeechEchoFilter.RecentSpeech(
            text: "I found the Preview button near the top of this window.",
            spokeAt: .now - .seconds(5),
            isSpeaking: false
        )
        session.emit(.finalized("top"))
        try await Task.sleep(for: .milliseconds(40))
        #expect(desktop.talk.ear.text.isEmpty && desktop.phase == .idle && suite.windows.pressed.isEmpty)
        #expect(desktop.talk.suppressedEchoReply == nil)

        session.emit(.finalized("Click Preview"))
        try await suite.skipPause(after: "Click Preview", in: desktop)
        try await suite.waitUntil {
            guard case let .review(control, .press, .exactName) = desktop.phase else { return false }
            return control.name == "Preview"
        }
        desktop.reset()

        desktop.beginSpeaking("You can scroll down to see the Preview button.", using: voice)
        let nextSession = try #require(backend.latestSession)
        nextSession.emit(.volatile("scroll down"))
        try await Task.sleep(for: .milliseconds(40))
        desktop.stopSpeaking()
        let expired = ContinuousClock.now - .seconds(5)
        desktop.talk.recentSpeech = SpeechEchoFilter.RecentSpeech(
            text: "You can scroll down to see the Preview button.",
            spokeAt: expired,
            isSpeaking: false
        )
        desktop.talk.suppressedEchoReply = DesktopTalk.SuppressedEcho(
            text: "You can scroll down to see the Preview button.",
            expiresAt: expired
        )
        #expect(desktop.echoDecision(for: "scroll down", on: mac) == .passThrough("scroll down"))
        #expect(desktop.talk.suppressedEchoReply == nil)
    }

    @Test("Same-length intervening edit invalidates text undo without reading field contents")
    func sameLengthInterveningEditInvalidatesTextUndo() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let field = FakePart(
            role: "AXTextField",
            title: "Search",
            frame: CGRect(x: 100, y: 120, width: 120, height: 24)
        )
        suite.windows.show([.window("Letter", [field])])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "Type hello into Search", on: mac)
        let look = try #require(desktop.request?.look)
        await desktop.approve(on: mac)
        #expect(desktop.talk.undo.count == 1)

        let front = try #require(suite.front.front)
        #expect(await desktop.isPendingTextUndoValid(in: front, look: look, on: mac))
        desktop.talk.noteInterveningFieldEdit()
        #expect(await !(desktop.isPendingTextUndoValid(in: front, look: look, on: mac)))

        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(!desktop.awaitsApproval && desktop.talk.undo.isEmpty)
        #expect(suite.windows.state.withLock { !$0.rolesOfReadTexts.contains("AXTextField") })

        let app = try FrontmostAppBundleID("com.example.letter")
        let menus = FakeMenus([FakeItem("Edit", items: [FakeItem("Undo Typing", key: "Z")])])
        let guardedField = AccessibilityElement(AXUIElementCreateApplication(995))
        let expected = FieldEditState(isFocused: true, characters: 5, caret: 5)
        menus.state.withLock { $0.fieldStates[guardedField] = expected }
        let menuFront = try FrontApp(
            processID: FakeMenus.processID, app: MenuApp(bundleID: app, name: "Letter"), opensWebPages: false
        )
        let cmd = try MenuCommandName(app: app, path: ["Edit", "Undo Typing"])
        let cmdZ = try MenuShortcut(modifiers: [.command], key: "Z")
        let reader = AccessibilityReader(port: menus)
        let epoch = desktop.talk.currentTextEditEpoch
        let counter = desktop.talk.textEditCounter
        guard case let .ready(press) = await reader.prepare(
            cmd,
            in: menuFront,
            requiringShortcut: cmdZ,
            requiringField: .init(element: guardedField, state: expected) { counter.value == epoch }
        ) else {
            Issue.record("Expected ready undo press")
            return
        }
        #expect(press.refusal() == nil)
        desktop.talk.noteInterveningFieldEdit()
        #expect(press.refusal() == .commandNotFound && press.perform() == .commandNotFound && menus.pressed.isEmpty)
    }

    @Test("Navigation commands preserve localized control matching before menu fallback")
    func navigationCommandPreservesLocalizedControlMatching() async throws {
        let mac = try suite.makeFreeMac()
        suite.windows.show([.window("Vista", [
            .button("Alejar").placed(x: 100, y: 100),
            .button("Acercar").placed(x: 200, y: 100)
        ])])
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        await desktop.take(utterance: "zoom out", on: mac)
        #expect(suite.windows.pressed == ["Alejar"])

        let menus = FakeMenus([FakeItem("View", items: [FakeItem("Zoom Out")])])
        let menuMac = try suite.makeFreeMac(menus: menus)
        let menuDesktop = menuMac.ask.services.desktop
        defer { menuDesktop.reset() }
        await menuDesktop.take(utterance: "zoom out", on: menuMac)
        #expect(menus.pressed == ["Zoom Out"])
    }

    @Test("Audio route switches recover automatically across repeated interruptions")
    func audioRouteSwitchRecovery() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.input = "custom-mic-uid"
        let desktop = mac.ask.services.desktop
        desktop.talk.ear.reopenPause = .milliseconds(1)
        defer { desktop.endTalk() }
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        let first = try #require(backend.latestSession)

        first.emit(.interrupted(.audioUnavailable))
        try await suite.waitUntil { backend.latestSession !== first && desktop.talk.ear.phase == .listening }
        let second = try #require(backend.latestSession)

        second.emit(.interrupted(.audioUnavailable))
        try await suite.waitUntil { backend.latestSession !== second && desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.isOn && desktop.talk.ear.problem == nil)
        #expect(backend.openedMicrophoneCount >= 3)
    }

    @Test("Microphone health detects quiet rooms, silent hardware, initial disconnects and mid-stream stalls")
    func microphoneHealthClassification() throws {
        let input = MacAudioInput(uid: "", echo: false)
        let start = ContinuousClock.now
        input.markStarted(at: start)
        #expect(input.health(at: start + .seconds(1)) == .active)
        #expect(input.health(at: start + .seconds(4)) == .disconnected(device: input.name))

        let quietRoom = try makePCMBuffer(frames: 16000, value: 0.0005)
        input.prepareForSpeech(quietRoom, at: start + .seconds(4))
        #expect(input.health(at: start + .seconds(4)) == .quietRoom)
        #expect(input.health(at: start + .seconds(8)) == .disconnected(device: input.name))

        let muted = try makePCMBuffer(frames: 16000, value: 0)
        for offset in 1 ... 4 { input.prepareForSpeech(muted, at: start + .seconds(8 + offset)) }
        #expect(input.health(at: start + .seconds(12)) == .silentHardware(device: input.name))
        #expect(input.health(at: start + .seconds(22)) == .disconnected(device: input.name))
        #expect(input.isSilent)
        #expect(input.silentMessage?.contains(input.name) == true)
    }

    @Test("Navigation commands qualify for fast complete pause")
    func navigationCommandsFastPause() throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        for command in ["next tab", "previous tab", "reload page", "zoom in", "scroll down a lot", "open desktop"] {
            #expect(desktop.isCommand(command, on: mac), "\(command)")
        }
    }
}
