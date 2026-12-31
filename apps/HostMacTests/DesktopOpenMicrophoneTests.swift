import Foundation
import Testing
@testable import VetroHost

@MainActor
@Suite("Each microphone that Vetro opens on the Mac closes by itself", .serialized, .timeLimit(.minutes(1)))
struct DesktopOpenMicrophoneTests {
    private let suite = DesktopAskTests()

    enum Ear: CaseIterable, CustomStringConvertible {
        case conversation, tap, hold, pause, wake, continuous, controls, pausedControls, calibration

        var description: String {
            switch self {
            case .conversation: "conversation"
            case .tap: "tap"
            case .hold: "hold"
            case .pause: "pause"
            case .wake: "wake"
            case .continuous: "continuous"
            case .controls: "voice controls"
            case .pausedControls: "voice controls in a pause"
            case .calibration: "calibration"
            }
        }

        var listening: DesktopPreferences.Listening {
            switch self {
            case .tap: .tap
            case .hold: .hold
            case .pause: .pause
            case .wake: .wake
            case .continuous: .continuous
            case .conversation, .controls, .pausedControls, .calibration: .conversation
            }
        }
    }

    private func open(_ ear: Ear, on mac: HostSessionController, with backend: FakeDictationBackend) async throws {
        let desktop = mac.ask.services.desktop
        mac.ask.services.preferences.listening = ear.listening
        switch ear {
        case .conversation: desktop.beginTalk(on: mac) { _ in backend }
        case .tap, .hold, .pause, .wake, .continuous: desktop.dictate(on: mac, using: backend)
        case .controls, .pausedControls:
            desktop.words = "Preview"
            await desktop.find(on: mac)
            if ear == .pausedControls { desktop.pause(on: mac) }
            desktop.listenForCommands(on: mac, using: backend)
        case .calibration:
            mac.ask.services.calibration.start()
            mac.ask.services.calibration.listen(on: mac) { _ in backend }
        }
        try await suite.waitUntil { backend.latestSession != nil }
    }

    @Test(
        "A lock closes each microphone in one second, also when nobody speaks [control:desktop-mic-lock]",
        arguments: Ear.allCases
    )
    func lockCloses(_ ear: Ear) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer {
            mac.ask.services.calibration.cancel()
            desktop.endTalk()
            desktop.reset()
        }
        let backend = FakeDictationBackend()
        try await open(ear, on: mac, with: backend)
        let session = try #require(backend.latestSession)
        #expect(session.cancelledCount == 0)
        suite.power.setScreenLocked(true)
        try await Task.sleep(for: .seconds(1))
        #expect(session.cancelledCount == 1)
        #expect(!desktop.isListening && !mac.ask.services.calibration.isListening)
        suite.power.setScreenLocked(false)
    }

    @Test("A quiet calibration line ends by itself, and Stop always works [control:desktop-mic-calibration]")
    func calibrationEnds() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let calibration = mac.ask.services.calibration
        defer { calibration.cancel() }
        #expect(calibration.longestLine == .seconds(10))
        calibration.longestLine = .milliseconds(200)
        let backend = FakeDictationBackend()
        calibration.start()
        calibration.listen(on: mac) { _ in backend }
        try await suite.waitUntil { backend.latestSession != nil }
        try await suite.waitUntil { !calibration.isListening }
        #expect(try #require(backend.latestSession).finishedCount == 1)

        calibration.longestLine = .seconds(10)
        calibration.listen(on: mac) { _ in backend }
        try await suite.waitUntil { calibration.isListening && backend.openedMicrophoneCount == 2 }
        let stuck = try #require(backend.latestSession)
        stuck.holdFinish()
        let first = Task { await calibration.stopListening() }
        try await suite.waitUntil { stuck.finishedCount == 1 }
        #expect(calibration.isListening)
        await calibration.stopListening()
        #expect(!calibration.isListening)
        stuck.releaseFinish()
        await first.value
    }
}
