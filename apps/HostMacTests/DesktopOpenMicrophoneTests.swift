import AppKit
import AskEngine
import Commander
import CoreProtocol
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import AccessibilityReader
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

    @Test(
        "The menu bar says that Vetro listens, and its Stop closes each microphone [control:desktop-mic-menu]",
        arguments: Ear.allCases
    )
    func menuRow(_ ear: Ear) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let services = mac.ask.services
        defer {
            services.stopListening()
            services.desktop.reset()
        }
        #expect(try menu(mac, expecting: ["Settings"]).lacks("Vetro is listening"))
        let backend = FakeDictationBackend()
        try await open(ear, on: mac, with: backend)
        #expect(services.isListening)
        try await suite.waitUntil { services.hasOpenMicrophone }
        #expect(try menu(mac, expecting: ["Vetro is listening", "Stop"]).showsAll)
        services.stopListening()
        #expect(!services.isListening)
        try await suite.waitUntil { backend.latestSession?.cancelledCount == 1 }
        #expect(try menu(mac, expecting: ["Settings"]).lacks("Vetro is listening"))
    }

    @Test("While no microphone is open, the menu bar does not say that Vetro listens [control:desktop-mic-waits]")
    func menuWaits() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let services = mac.ask.services
        defer { services.stopListening() }
        services.desktop.beginTalk(on: mac) { _ in FakeDictationBackend() }
        try await suite.waitUntil { services.desktop.talk.ear.phase == .listening }
        let letter = suite.front.front
        suite.front.front = nil
        try await suite.waitUntil { services.desktop.stage == .held }
        let text = try menu(mac, expecting: ["Vetro is about to listen", "Stop", "Vetro is listening"])
        #expect(text.contains("Vetro is about to listen") && text.contains("Stop"), "\(text)")
        #expect(text.lacks("Vetro is listening"), "\(text)")
        services.stopListening()
        let backend = FakeDictationBackend()
        backend.suspendNextStartDuringPreparation()
        suite.front.front = letter
        services.calibration.start()
        services.calibration.listen(on: mac) { _ in backend }
        await backend.waitUntilPreparationEntered()
        #expect(services.isListening && !services.hasOpenMicrophone)
        backend.resumePreparation()
        try await suite.waitUntil { services.hasOpenMicrophone }
    }

    private func menu(_ mac: HostSessionController, expecting words: [String]) throws -> VisibleText {
        try visibleText(of: HostMenuBarView(
            controller: mac, lifecycleStore: makeTestLifecycleStore(), settingsRoute: .constant(.remoteAccess)
        ), expecting: words)
    }

    enum Turn: CaseIterable { case off, onAgain }

    @Test(
        "The microphone button never touches the card that waits [control:desktop-mic-card]",
        arguments: Turn.allCases
    )
    func cardStays(_ turn: Turn) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let backend = FakeDictationBackend()
        mac.ask.services.preferences.speech.openInput = { _ in backend }
        let desktop = mac.ask.services.desktop
        defer {
            desktop.endTalk()
            desktop.reset()
        }
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        await desktop.take(utterance: "Preview then Search", on: mac)
        let card = desktop.phase
        #expect(desktop.awaitsApproval && desktop.remaining.count == 1)
        await desktop.pressMicrophone(on: mac)
        #expect(!desktop.isListening && desktop.phase == card && desktop.remaining.count == 1)
        guard turn == .onAgain else { return }
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(desktop.phase == card && desktop.remaining.count == 1)
    }

    @Test("The card says what one Escape and two do now [control:desktop-escape-hint]")
    func escapeHint() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        #expect(desktop.escapeKeys(isBarKey: false) == .stopsAfterTwo)
        await desktop.take(utterance: "Click Preview", on: mac)
        #expect(desktop.escapeKeys(isBarKey: true) == .stopsHere)
        #expect(desktop.escapeKeys(isBarKey: false) == .pausesThenStops)
        let pause = try #require(desktop.takeoverHandler(on: mac))
        pause(0)
        #expect(desktop.isPaused)
        desktop.reset()
        await desktop.take(utterance: "Type tea in Search", on: mac)
        #expect(desktop.escapeKeys(isBarKey: false) == .endsStepThenStops)
        let end = try #require(desktop.takeoverHandler(on: mac))
        end(0)
        #expect(!desktop.awaitsApproval && !desktop.isBusy)
    }

    enum Click: CaseIterable { case whileListening, whileFinishing }

    @Test(
        "A click on the microphone right after a sentence keeps the sentence [control:desktop-mic-finish]",
        arguments: Click.allCases
    )
    func finishesTheSentence(_ click: Click) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let backend = FakeDictationBackend()
        mac.ask.services.preferences.speech.openInput = { _ in backend }
        let desktop = mac.ask.services.desktop
        defer {
            desktop.endTalk()
            desktop.reset()
        }
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        let session = try #require(backend.latestSession)
        if click == .whileFinishing { session.holdFinish() }
        session.emit(.finalized("Click Preview"))
        try await suite.waitUntil { desktop.talk.ear.text == "Click Preview" }
        if click == .whileFinishing { try await suite.waitUntil { desktop.talk.ear.phase == .finishing } }
        await desktop.pressMicrophone(on: mac)
        #expect(session.finishedCount == 1 && desktop.microphone != .open)
        session.releaseFinish()
        try await suite.waitUntil { desktop.awaitsApproval && !desktop.talk.isOn }
        #expect(desktop.pendingCall == .press("Preview") && suite.windows.pressed.isEmpty)
        #expect(backend.openedMicrophoneCount == 1)
    }
}

extension DesktopOpenMicrophoneTests {
    @Test(
        "After a finished step, one click starts the next dictation [control:desktop-mic-again]",
        arguments: [DesktopPreferences.Listening.tap, .hold, .pause, .wake, .continuous]
    )
    func nextRequest(_ listening: DesktopPreferences.Listening) async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let backend = FakeDictationBackend()
        let options = mac.ask.services.preferences
        (options.listening, options.speech.openInput) = (listening, { _ in backend })
        let desktop = mac.ask.services.desktop
        defer {
            desktop.draft.clear()
            desktop.reset()
        }
        await desktop.take(utterance: "Click Preview", on: mac)
        await desktop.approveShown(on: mac)
        guard case .ended = desktop.phase else {
            Issue.record("No finished step, found \(desktop.phase)")
            return
        }
        #expect(desktop.takesNewRequest)
        if listening == .hold { desktop.holdMicrophone(on: mac) } else { await desktop.pressMicrophone(on: mac) }
        try await suite.waitUntil { desktop.draft.phase == .listening }
        #expect(desktop.talk.notice == nil && backend.openedMicrophoneCount == 1)
        desktop.draft.clear()
        desktop.reset()
        await desktop.take(utterance: "Type tea in Search", on: mac)
        let card = desktop.phase
        await desktop.pressMicrophone(on: mac)
        #expect(desktop.noticeLine(on: mac)?.text == "Finish this step, then talk.")
        #expect(desktop.phase == card && backend.openedMicrophoneCount == 1)
    }

    @Test("While a connected tool waits, a closed microphone is not red [control:desktop-mic-tool]")
    func toolWaits() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let (desktop, link) = (mac.ask.services.desktop, mac.ask.services.link)
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            desktop.endTalk()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = try #require(suite.front.front)
        link.connect(on: mac, to: app, readOnly: false, path: folder.appending(path: "test.sock").path)
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        let look = Task { await link.handle(.look("Preview"), from: Data([1]), on: mac) }
        defer { look.cancel() }
        try await suite.waitUntil { if case .share = desktop.phase { true } else { false } }
        #expect(desktop.microphone == .open)
        #expect(desktop.liveHint(on: mac) == "Answer the connected tool first, or say “Stop”")
        try #require(backend.latestSession).emit(.finalized("Good morning"))
        try await suite.waitUntil { !desktop.talk.ear.isRecording }
        try await Task.sleep(for: .milliseconds(150))
        #expect(desktop.talk.isOn && desktop.microphone == .waiting)
        #expect(desktop.liveHint(on: mac) == "Answer the connected tool first" && desktop.liveWords == nil)
        await link.share(on: mac)
        _ = await look.value
        try await suite.waitUntil { desktop.microphone == .open }
    }

    @Test("For a step of a connected tool, the card says that Escape ends it [control:desktop-escape-tool]")
    func toolEscape() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let (desktop, link) = (mac.ask.services.desktop, mac.ask.services.link)
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = try #require(suite.front.front)
        link.connect(on: mac, to: app, readOnly: false, path: folder.appending(path: "test.sock").path)
        let look = Task { await link.handle(.look("Preview"), from: Data([1]), on: mac) }
        defer { look.cancel() }
        try await suite.waitUntil { if case .share = desktop.phase { true } else { false } }
        await link.share(on: mac)
        let answer = await look.value
        let id = try #require(UUID(uuidString: String(answer.dropFirst().prefix(36))))
        let click = Task { await link.handle(.click(id), from: Data([1]), on: mac) }
        defer { click.cancel() }
        try await suite.waitUntil { desktop.awaitsApproval }
        guard case let .review(control, action, _) = desktop.phase else { return }
        let card = DesktopControlReview(
            mac: mac,
            desktop: desktop,
            control: control,
            action: action,
            work: .constant(nil),
            hovering: .constant(false)
        )
        let text = try visibleText(of: card.frame(width: 620), expecting: ["ends this step", "stops everything"])
        #expect(text.showsAll, "\(text)")
    }

    @Test("A click on the microphone keeps the place that “this” means [control:desktop-mic-point]")
    func keepsThePlace() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.pointing = true
        suite.windows.show([.window("Doc", [.button("Preview").placed(x: 100, y: 100)])])
        let desktop = mac.ask.services.desktop
        defer {
            suite.windows.state.withLock { $0.beforeScreenPart = nil }
            desktop.endTalk()
            desktop.reset()
        }
        desktop.talk.pointerProvider = { (GroundingPoint(x: 120, y: 110), .now) }
        let backend = FakeDictationBackend()
        desktop.beginTalk(on: mac) { _ in backend }
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        let session = try #require(backend.latestSession)
        session.holdFinish()
        session.emit(.volatile("click this"))
        try await suite.waitUntil { desktop.talk.frozenTarget?.isResolved == true }
        suite.windows.edit("AXButton") { $0.title = "Delete" }
        suite.windows.state.withLock { $0.beforeScreenPart = { Thread.sleep(forTimeInterval: 0.08) } }
        session.releaseFinish(lastWords: "click this")
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { !desktop.talk.isOn && desktop.phase != .idle && desktop.phase != .looking }
        #expect(desktop.phase == .ended(.changed) && suite.windows.pressed.isEmpty)
    }

    @Test("A stopped start opens no Mac microphone in the talk of a phone [control:desktop-mic-stale]")
    func stoppedStart() async throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let (macEar, phoneEar) = (FakeDictationBackend(), FakeDictationBackend())
        let options = mac.ask.services.preferences
        (options.hearNames, options.speech.openInput) = (true, { _ in macEar })
        let desktop = mac.ask.services.desktop
        let scan = Mutex((hasStarted: false, isHeld: true))
        defer {
            scan.withLock { $0.isHeld = false }
            suite.windows.state.withLock { $0.beforeScreenPart = nil }
            desktop.endTalk()
            desktop.reset()
        }
        suite.windows.state.withLock { state in
            state.beforeScreenPart = {
                scan.withLock { $0.hasStarted = true }
                while scan.withLock(\.isHeld) { Thread.sleep(forTimeInterval: 0.002) }
            }
        }
        desktop.beginTalk(on: mac)
        try await suite.waitUntil { scan.withLock(\.hasStarted) }
        desktop.endTalk()
        desktop.words = "a request by hand"
        desktop.talk.hearPhone("Sam’s iPhone")
        desktop.beginTalk(on: mac) { _ in phoneEar }
        scan.withLock { $0.isHeld = false }
        try await Task.sleep(for: .milliseconds(200))
        #expect(macEar.totalStarts == 0 && !desktop.talk.ear.isRecording)
        desktop.words = ""
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(macEar.totalStarts == 0 && phoneEar.openedMicrophoneCount == 1)
    }

    @Test("Watch and Learn shows nothing red, because it opens no microphone [control:desktop-mic-red]")
    func recorderIsNotRed() throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.talk.recorder.cancel() }
        #expect(desktop.talk.recorder.start(on: mac))
        let card = DesktopSkillRecorderView(mac: mac, desktop: desktop).frame(width: 560).padding(16)
        let image = try #require(NSBitmapImageRep(data: hostPNG(of: card, in: .aqua)))
        var red = 0
        for x in 0 ..< image.pixelsWide {
            for y in 0 ..< image.pixelsHigh {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent - max(color.greenComponent, color.blueComponent) > 0.4 { red += 1 }
            }
        }
        #expect(red == 0 && !desktop.isListening, "\(red) red points")
    }

    @Test("Stop also ends the voice of Vetro [control:desktop-mic-voice]")
    func stopsTheVoice() throws {
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let voice = SpokenAnswerDouble()
        desktop.beginTalk(on: mac) { _ in FakeDictationBackend() }
        desktop.beginSpeaking("Which one do you mean?", using: voice)
        #expect(desktop.readingAnswer && voice.isSpeaking)
        desktop.stopTalking()
        #expect(!desktop.readingAnswer && !voice.isSpeaking && !desktop.talk.isOn)
    }
}

@MainActor
private final class SpokenAnswerDouble: AnswerSpeech {
    private(set) var isSpeaking = false

    func read(_: String) { isSpeaking = true }
    func stop() { isSpeaking = false }
}
