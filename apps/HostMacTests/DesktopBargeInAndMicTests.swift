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
        try await Task.sleep(for: .milliseconds(100))
        #expect(desktop.readingAnswer && voice.isSpeaking)
        session.emit(.volatile("The Preview button is at the top"))
        try await Task.sleep(for: .milliseconds(160))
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
        try await Task.sleep(for: .milliseconds(100))
        #expect(desktop.readingAnswer && desktop.talk.ear.partial.isEmpty && desktop.talk.heard.isEmpty)

        desktop.stopSpeaking()
        #expect(!desktop.readingAnswer)
        desktop.talk.recentSpeech = SpeechEchoFilter.RecentSpeech(
            text: "I found the Preview button near the top of this window.",
            spokeAt: .now - .seconds(5),
            isSpeaking: false
        )
        session.emit(.finalized("top"))
        try await Task.sleep(for: .milliseconds(160))
        #expect(desktop.talk.ear.text.isEmpty && desktop.phase == .idle && suite.windows.pressed.isEmpty)
    }

    @Test("Audio route switches recover automatically across repeated interruptions")
    func audioRouteSwitchRecovery() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.input = "custom-mic-uid"
        let desktop = mac.ask.services.desktop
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
        #expect(input.health(at: start + .seconds(4)) == .disconnected(device: "System input"))

        let quietRoom = try makePCMBuffer(frames: 16000, value: 0.0005)
        input.prepareForSpeech(quietRoom, at: start + .seconds(4))
        #expect(input.health(at: start + .seconds(4)) == .quietRoom)
        #expect(input.health(at: start + .seconds(8)) == .disconnected(device: "System input"))

        let muted = try makePCMBuffer(frames: 16000, value: 0)
        for offset in 1 ... 4 { input.prepareForSpeech(muted, at: start + .seconds(8 + offset)) }
        #expect(input.health(at: start + .seconds(12)) == .silentHardware(device: "System input"))
        #expect(input.health(at: start + .seconds(22)) == .disconnected(device: "System input"))
        #expect(input.isSilent)
        #expect(input.silentMessage?.contains("System input") == true)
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
