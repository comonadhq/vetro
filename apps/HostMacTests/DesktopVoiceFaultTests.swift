import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Each failure of voice has one text and one button", .serialized, .timeLimit(.minutes(1)))
struct DesktopVoiceFaultTests {
    private let suite = DesktopAskTests()

    struct Fault: Sendable, CustomTestStringConvertible {
        let error: DictationBackendError
        var microphones = [DictationMicrophone(id: "desk", name: "Desk Microphone", device: 1)]
        var language = "en-GB"
        let text: String
        let button: String

        var testDescription: String { button + ": " + text }
    }

    nonisolated static let faults = [
        Fault(
            error: .permissionDenied,
            text: "Vetro can’t use the microphone. Turn on Vetro for Mac in Privacy & Security, Microphone.",
            button: "Open Settings"
        ),
        Fault(
            error: .needsDownload("en-GB"),
            text: "Vetro needs the English (United Kingdom) speech file from Apple. You can type in the meantime.",
            button: "Download"
        ),
        Fault(
            error: .audioEngineFailed("no input"),
            microphones: [],
            text: "This Mac has no microphone. On your iPhone, open Vetro and tap Use as Microphone.",
            button: "Other Ways"
        ),
        Fault(
            error: .audioEngineFailed("busy"),
            text: "The microphone didn’t start. Check it in Sound settings.",
            button: "Open Sound Settings"
        ),
        Fault(
            error: .unsupportedLocale,
            language: "eu-ES",
            text: "Apple Speech doesn’t know this language. Whisper Base does.",
            button: "Download"
        ),
        Fault(
            error: .unsupportedLocale,
            language: "zu-ZA",
            text: "Vetro doesn’t know this speech language. Choose a different one.",
            button: "Choose Language"
        ),
        Fault(
            error: .onDeviceAssetUnavailable,
            text: "Speech isn’t ready on this Mac. Wait a moment.",
            button: "Try Again"
        ),
        Fault(error: .analyzerFailed("raw"), text: "Vetro stopped listening because of a fault.", button: "Talk Again")
    ]

    private func makeMac(
        _ backend: FakeDictationBackend, listening: DesktopPreferences.Listening = .conversation
    ) throws -> HostSessionController {
        let mac = try suite.makeMac()
        let options = mac.ask.services.preferences
        options.speech.openInput = { _ in backend }
        options.speech.language.availability = { _ in .missing("en-GB") }
        options.speech.language.backend = backend
        (options.language, options.listening) = ("en-GB", listening)
        return mac
    }

    @Test(
        "A failure closes the microphone and shows one text with one button [control:desktop-voice-fault]",
        arguments: faults.map { ($0, DesktopPreferences.Listening.conversation) } + faults.prefix(2).map { ($0, .tap) }
    )
    func fault(_ fault: Fault, listening: DesktopPreferences.Listening) async throws {
        let backend = FakeDictationBackend()
        let mac = try makeMac(backend, listening: listening)
        mac.ask.services.preferences.language = fault.language
        mac.ask.services.preferences.microphones.available = { fault.microphones }
        mac.ask.services.preferences.microphones.automatic = { fault.microphones.first }
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        backend.setStartError(fault.error)
        await desktop.pressMicrophone(on: mac)
        try await suite.waitUntil { desktop.talk.notice != nil }
        let line = try #require(desktop.noticeLine(on: mac))
        #expect(line.text.hasPrefix(fault.text), "\(line.text)")
        #expect(line.ways.map(\.title) == [fault.button])
        #expect(!desktop.isListening && backend.openedMicrophoneCount == 0)
        #expect(!fault.microphones.isEmpty || backend.totalStarts == 0)
        #expect(!line.text.contains("raw") && !line.text.contains("→"))
    }

    @Test("Turn On and Talk listens at once when the speech file is there [control:desktop-voice-first]")
    func turnOnReady() async throws {
        let backend = FakeDictationBackend()
        let mac = try makeMac(backend)
        mac.ask.services.preferences.speech.language.availability = { .ready($0.identifier(.bcp47)) }
        let desktop = mac.ask.services.desktop
        defer { desktop.endTalk() }
        #expect(!mac.ask.isOn)
        await desktop.turnOnAndTalk(on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(mac.ask.isOn && desktop.talk.notice == nil)
        #expect(backend.assets.state.withLock { $0.downloads.isEmpty })
    }

    @Test("Turning Ask on gets a missing speech file, and nothing listens until a click [control:desktop-voice-file]")
    func turnOnMissing() async throws {
        let backend = FakeDictationBackend()
        let mac = try makeMac(backend)
        let desktop = mac.ask.services.desktop
        let assets = backend.assets
        defer { desktop.endTalk() }
        await desktop.turnOnAndTalk(on: mac)
        try await suite.waitUntil { assets.state.withLock { $0.downloads == ["en-GB"] } }
        let callback = assets.state.withLock(\.progress)
        let progress = try #require(callback)
        progress(40)
        var line = try #require(desktop.noticeLine(on: mac))
        #expect(line.text == "Getting English (United Kingdom) speech from Apple. You can type in the meantime.")
        #expect(line.percent == 40 && line.ways == [.cancelDownload(.apple)])

        await desktop.take(.cancelDownload(.apple), on: mac)
        line = try #require(desktop.noticeLine(on: mac))
        #expect(line.ways.map(\.title) == ["Download"] && line.percent == nil)
        assets.finish()

        assets.state.withLock { $0.failure = .onDeviceAssetUnavailable }
        await desktop.take(.speechFile("Download"), on: mac)
        try await suite.waitUntil { assets.state.withLock { $0.downloads.count == 2 } }
        assets.finish()
        try await suite.waitUntil { desktop.noticeLine(on: mac)?.ways.map(\.title) == ["Try Again"] }
        #expect(desktop.noticeLine(on: mac)?.text.hasSuffix("didn’t arrive. Check the network.") == true)

        assets.state.withLock { $0.failure = nil }
        await desktop.take(.speechFile("Try Again"), on: mac)
        try await suite.waitUntil { assets.state.withLock { $0.downloads.count == 3 } }
        assets.finish()
        try await suite.waitUntil { desktop.noticeLine(on: mac)?.text == "Ready." }
        try await Task.sleep(for: .milliseconds(40))
        #expect(backend.totalStarts == 0 && !desktop.isListening)

        await desktop.take(.talk("Talk"), on: mac)
        try await suite.waitUntil { desktop.talk.ear.phase == .listening }
        #expect(desktop.talk.notice == nil && backend.openedMicrophoneCount == 1)
    }

    @Test("Cancel stops only the download that its card names [control:desktop-voice-cancel]")
    func cancelsItsOwnDownload() async throws {
        let backend = FakeDictationBackend()
        let mac = try makeMac(backend)
        let (desktop, setup) = (mac.ask.services.desktop, mac.ask.services.preferences.speech.language)
        defer { backend.assets.finish() }
        await desktop.turnOn(on: mac)
        try await suite.waitUntil { backend.assets.state.withLock { $0.downloads == ["en-GB"] } }
        let files = DesktopSpeech.Files(language: setup.status, whisper: .downloading(10))
        let whisper = DesktopVoiceFault.unknownLanguage(knownToWhisper: true).line(files)
        #expect(whisper.ways.map(\.title) == ["Cancel"])
        await desktop.take(whisper.ways[0], on: mac)
        #expect(setup.status == .downloading("en-GB", 0) && setup.busy)
        let apple = DesktopVoiceFault.speechFile("en-GB").line(files)
        #expect(apple.ways.map(\.title) == ["Cancel"] && apple.ways != whisper.ways)
        await desktop.take(apple.ways[0], on: mac)
        #expect(setup.status == .missing("en-GB") && !setup.busy)
    }

    @Test("Turning Ask on in Settings gets the file and opens no microphone [control:desktop-voice-settings]")
    func turnOnInSettings() async throws {
        let backend = FakeDictationBackend()
        let mac = try makeMac(backend)
        let options = mac.ask.services.preferences
        options.speech.language.availability = { _ in
            try? await Task.sleep(for: .milliseconds(60))
            return .missing("en-GB")
        }
        let turnsOn = Task { await mac.ask.services.desktop.turnOn(on: mac) }
        try await suite.waitUntil { mac.ask.isOn }
        await options.speech.language.checkOnce(options.locale)
        await turnsOn.value
        #expect(mac.ask.services.desktop.talk.notice == nil)
        try await suite.waitUntil { backend.assets.state.withLock { $0.downloads == ["en-GB"] } }
        backend.assets.finish()
        try await suite.waitUntil { mac.ask.services.preferences.speech.language.status == .ready("en-GB") }
        #expect(backend.totalStarts == 0)
    }

    @Test("A different language takes the fault of the old one away [control:desktop-voice-language]")
    func otherLanguage() throws {
        let mac = try makeMac(FakeDictationBackend())
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        for fault in [DesktopVoiceFault.speechFile("de-DE"), .unknownLanguage(knownToWhisper: false)] {
            desktop.talk.notice = .fault(fault)
            desktop.speak("fr-FR", on: mac)
            #expect(desktop.talk.notice == nil && mac.ask.services.preferences.language == "fr-FR")
        }
        desktop.talk.notice = .fault(.microphoneFailed)
        desktop.speak("de-DE", on: mac)
        #expect(desktop.talk.notice == .fault(.microphoneFailed))
    }

    @Test("The offer names the chosen key, also when another app uses it [control:desktop-voice-key]", arguments: [
        DesktopShortcut.Key.space, .letter
    ], [true, false])
    func takenKey(_ key: DesktopShortcut.Key, isFree: Bool) throws {
        let mac = try makeMac(FakeDictationBackend())
        mac.turnAsk(true)
        let shortcut = DesktopShortcut(
            defaults: nil,
            register: { _, _, _ in isFree },
            registerTyping: { _, _, _ in true },
            registerApproval: { _, _, _ in true }
        )
        #expect(shortcut.needsChoice)
        #expect(shortcut.offer.hasPrefix("Press ⌃⇧Space in any app to talk") && shortcut.otherKey == .space)
        shortcut.select(key, on: mac)
        #expect(shortcut.selection == key && shortcut.unavailable == !isFree && shortcut.needsChoice == !isFree)
        guard !isFree else {
            #expect(shortcut.offer.hasPrefix("Press \(key.title) in any app to talk"))
            return
        }
        #expect(shortcut.offer == "Another app uses \(key.title). Choose a different key, or none.")
        #expect(shortcut.otherKey == (key == .space ? .letter : .space))
    }

    @Test(
        "The question of macOS comes to the front, and the first talk still starts [control:desktop-voice-prompt]",
        arguments: [DesktopPreferences.Listening.conversation, .tap]
    )
    func questionInFront(_ listening: DesktopPreferences.Listening) async throws {
        let mac = try makeMac(FakeDictationBackend(), listening: listening)
        let options = mac.ask.services.preferences
        options.speech.language.availability = { .ready($0.identifier(.bcp47)) }
        let question = MicrophoneQuestion()
        options.speech.openInput = { _ in question }
        options.microphones.access = { question.access }
        let desktop = mac.ask.services.desktop
        defer {
            desktop.endTalk()
            desktop.draft.clear()
        }
        let letter = suite.front.front
        await desktop.turnOnAndTalk(on: mac)
        try await suite.waitUntil { question.isShown }
        suite.front.front = try windowOfQuestion()
        for _ in 0 ..< 2 {
            _ = desktop.refreshDraft(on: mac)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(desktop.stage == .asking && desktop.talk.notice == nil && desktop.microphone == .waiting)
        question.allow()
        try await suite.waitUntil { desktop.microphone == .open }
        _ = desktop.refreshDraft(on: mac)
        suite.front.front = letter
        try await Task.sleep(for: .milliseconds(50))
        #expect(desktop.microphone == .open && desktop.talk.notice == nil)
        #expect(question.backend.openedMicrophoneCount == 1)
        #expect(DesktopTarget.Block.question.text == "macOS has a question. Answer it, then talk.")
    }

    private func windowOfQuestion(
        from name: String = "UserNotificationCenter", process: Int32 = 88
    ) throws -> FrontApp {
        try FrontApp(
            processID: process,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.apple." + name), name: name),
            opensWebPages: false
        )
    }

    @Test("While macOS asks, Vetro says it, and the answer starts one microphone [control:desktop-voice-question]")
    func question() async throws {
        let mac = try makeMac(FakeDictationBackend(), listening: .hold)
        let question = MicrophoneQuestion()
        mac.ask.services.preferences.speech.openInput = { _ in question }
        mac.ask.services.preferences.microphones.access = { question.access }
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.draft.clear() }
        desktop.holdMicrophone(on: mac)
        try await suite.waitUntil { question.isShown }
        #expect(desktop.stage == .asking)
        #expect(DesktopTalk.Stage.asking.title == "macOS asks for the microphone. Click Allow.")
        desktop.releaseMicrophone()
        try await Task.sleep(for: .milliseconds(40))
        #expect(desktop.draft.isRecording)
        question.allow()
        try await suite.waitUntil { desktop.draft.phase == .listening }
        #expect(question.backend.openedMicrophoneCount == 1)
        desktop.releaseMicrophone()
        try await suite.waitUntil { !desktop.draft.isRecording }
    }
}

extension DesktopVoiceFaultTests {
    @Test(
        "A later question of macOS closes the microphone, also in the first sentence [control:desktop-voice-later]",
        arguments: [DesktopPreferences.Listening.conversation, .tap]
    )
    func laterQuestion(_ listening: DesktopPreferences.Listening) async throws {
        let mac = try makeMac(FakeDictationBackend(), listening: listening)
        let options = mac.ask.services.preferences
        options.speech.language.availability = { .ready($0.identifier(.bcp47)) }
        let question = MicrophoneQuestion()
        options.speech.openInput = { _ in question }
        options.microphones.access = { question.access }
        let desktop = mac.ask.services.desktop
        defer {
            desktop.endTalk()
            desktop.draft.clear()
        }
        let letter = suite.front.front
        await desktop.turnOnAndTalk(on: mac)
        try await suite.waitUntil { question.isShown }
        suite.front.front = try windowOfQuestion()
        question.allow()
        try await suite.waitUntil { desktop.microphone == .open }
        suite.front.front = letter
        try await Task.sleep(for: .milliseconds(50))
        let session = try #require(question.backend.latestSession)
        #expect(desktop.microphone == .open && session.cancelledCount == 0)
        suite.front.front = try windowOfQuestion()
        try await suite.waitUntil { session.cancelledCount == 1 }
        #expect(desktop.microphone != .open && question.backend.openedMicrophoneCount == 1)
    }

    @Test(
        "A question of another part of macOS closes the microphone at once [control:desktop-voice-other]",
        arguments: [DesktopPreferences.Listening.conversation, .tap]
    )
    func otherQuestion(_ listening: DesktopPreferences.Listening) async throws {
        let mac = try makeMac(FakeDictationBackend(), listening: listening)
        let options = mac.ask.services.preferences
        options.speech.language.availability = { .ready($0.identifier(.bcp47)) }
        let question = MicrophoneQuestion()
        options.speech.openInput = { _ in question }
        options.microphones.access = { question.access }
        let desktop = mac.ask.services.desktop
        defer {
            desktop.endTalk()
            desktop.draft.clear()
        }
        await desktop.turnOnAndTalk(on: mac)
        try await suite.waitUntil { question.isShown }
        suite.front.front = try windowOfQuestion()
        try await suite.waitUntil { desktop.talk.prompt == .open(by: 88) }
        question.allow()
        try await suite.waitUntil { desktop.microphone == .open }
        let session = try #require(question.backend.latestSession)
        let start = ContinuousClock.now
        suite.front.front = try windowOfQuestion(from: "CoreLocationAgent", process: 89)
        try await suite.waitUntil { session.cancelledCount == 1 }
        #expect(start.duration(to: .now) < .seconds(1) && desktop.microphone != .open)
    }

    @Test("After the answer, the question has 2 seconds to close [control:desktop-voice-answered]")
    func promptSteps() {
        #expect(MicrophonePrompt.longestClose == .seconds(2))
        let now = ContinuousClock.now
        let limit = now + MicrophonePrompt.longestClose
        let (none, open, closes) = (
            MicrophonePrompt.none,
            MicrophonePrompt.open(by: 88),
            MicrophonePrompt.closes(by: 88, before: limit)
        )
        #expect(MicrophonePrompt(.notAsked) == .open(by: nil))
        #expect(MicrophonePrompt(.allowed) == none && MicrophonePrompt(.refused) == none)
        #expect(none.next(.notAsked, shownBy: 88, at: now) == none)
        for start in [MicrophonePrompt.open(by: nil), open] {
            #expect(start.next(.notAsked, shownBy: 88, at: now) == open)
            #expect(start.next(.notAsked, shownBy: nil, at: now) == start)
            #expect(start.next(.allowed, shownBy: 88, at: now) == closes)
            #expect(start.next(.allowed, shownBy: nil, at: now) == none)
        }
        #expect(open.next(.allowed, shownBy: 89, at: now) == none)
        #expect(closes.next(.allowed, shownBy: 88, at: now + .seconds(1)) == closes)
        for process in [89, nil] as [Int32?] {
            #expect(closes.next(.allowed, shownBy: process, at: now + .seconds(1)) == none)
        }
        #expect(closes.next(.allowed, shownBy: 88, at: limit) == none)
    }
}

final class MicrophoneQuestion: DictationInput {
    let backend = FakeDictationBackend()
    private let state = Mutex<(answered: Bool, waiting: CheckedContinuation<Void, Never>?)>((false, nil))

    var access: DesktopMicrophones.Access { state.withLock { $0.answered } ? .allowed : .notAsked }
    var isShown: Bool { state.withLock { $0.waiting != nil } }

    func allow() {
        state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.answered = true
            defer { state.waiting = nil }
            return state.waiting
        }?.resume()
    }

    func requestMicrophonePermission() async -> DictationPermissionStatus {
        if access == .notAsked {
            await withCheckedContinuation { waiting in state.withLock { $0.waiting = waiting } }
        }
        return .granted
    }

    func startSession(
        locale: Locale, isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        try await backend.startSession(locale: locale, isStillAuthorized: isStillAuthorized)
    }
}
