import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test(
        "Allow starts the microphone of Ask with no second tap [control:voice-question-ask]",
        arguments: [false, true]
    )
    func allowStartsAsk(isActiveBeforeTheAnswer: Bool) async throws {
        let phone = try await askPhone()
        let backend = FakeDictationBackend()
        backend.holdMicrophoneQuestion()
        phone.store.voiceRemote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition(label: "the question") { backend.isMicrophoneQuestionShown }
        await phone.store.handleScenePhaseChange(.inactive)
        if isActiveBeforeTheAnswer {
            await phone.store.handleScenePhaseChange(.active)
            backend.answerMicrophoneQuestion(.granted)
        } else {
            backend.answerMicrophoneQuestion(.granted)
            try await Task.sleep(for: .milliseconds(60))
            #expect(backend.openedMicrophoneCount == 0)
            await phone.store.handleScenePhaseChange(.active)
        }
        try await waitForClientCondition(timeout: .seconds(3), label: "the microphone") {
            phone.store.voiceRemote.draft.phase == .listening
        }
        #expect(backend.openedMicrophoneCount == 1)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("The notice about a card goes away with the card, and typing shows none [control:voice-card-notice]")
    func cardNoticeGoesWithTheCard() async throws {
        let phone = try await askPhone()
        let store = phone.store
        let id = try await phone.start("press Save")
        let typed = try await phone.receiveStep(id)
        try await waitForClientCondition { store.isApprovalPanelOpen }
        #expect(store.voiceRemote.notice == nil)
        store.applyApprovalControl(.approvalEnded(id: typed.id, .done))
        store.closeApproval(typed.id)
        store.closeAsk()

        let backend = FakeDictationBackend()
        store.voiceRemote.startListening(on: store, backend: backend)
        try await waitForClientCondition { store.voiceRemote.draft.phase == .listening }
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        #expect(store.voiceRemote.phase == .pausedForApproval)
        #expect(store.voiceRemote.notice?.key == "Answer the card by hand first. Your voice can’t approve.")
        store.applyApprovalControl(.approvalEnded(id: request.id, .done))
        #expect(store.voiceRemote.notice == nil)
        #expect(store.voiceRemote.phase == .idle)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "With no open work, a phrase with a stop word becomes a request [control:voice-halt-request]",
        arguments: ["Pause the music", "End the call", "Para abrir el correo", "Cancel the order", "停止ボタンを押す"]
    )
    func haltWordStartsARequest(phrase: String) async throws {
        let phone = try await askPhone()
        var asked: [String] = []
        await phone.store.voiceRemote.handleTranscript(phrase, on: phone.store) { words, _ in asked.append(words) }
        #expect(asked == [phrase])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "With no open work, only a stop word gives no request [control:voice-halt-only]",
        arguments: ["Stop", "stop please", "Basta", "停止"]
    )
    func onlyAHaltWordGivesNoRequest(phrase: String) async throws {
        let phone = try await askPhone()
        var asked: [String] = []
        await phone.store.voiceRemote.handleTranscript(phrase, on: phone.store) { words, _ in asked.append(words) }
        #expect(asked.isEmpty)
        #expect(phone.store.voiceRemote.notice?.key == "Stopped listening.")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "While Ask works, each phrase that starts with a stop word stops it one time [control:voice-halt-stops]",
        arguments: ["Stop", "Pause the music", "End the call", "Para abrir el correo"]
    )
    func haltWordStopsOpenWork(phrase: String) async throws {
        let phone = try await askPhone()
        let id = try await phone.start("press Save")
        await phone.store.voiceRemote.handleTranscript(phrase, on: phone.store)
        try await waitForCondition { await phone.requests().contains { $0.id == id && $0.request == .stop } }
        #expect(await phone.requests().count { $0.request == .stop } == 1)
        #expect(await phone.requests().count { $0.request.isStart } == 1)
        #expect(phone.store.voiceRemote.notice?.key == "Stopped. Say it again if you meant a control in the app.")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A stop word alone closes the open microphone, and more words go on [control:voice-halt-microphone]")
    func onlyAHaltWordClosesTheMicrophone() async throws {
        let phone = try await askPhone()
        let remote = phone.store.voiceRemote
        let backend = FakeDictationBackend()
        remote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition { remote.draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Stop"))
        session.emit(.finalized("the music"))
        try await Task.sleep(for: .milliseconds(1200))
        #expect(remote.isActive && remote.draft.text == "Stop the music")
        remote.cancelListening()

        remote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition { remote.draft.phase == .listening }
        try #require(backend.latestSession).emit(.finalized("Stop"))
        try await waitForClientCondition(timeout: .seconds(4), label: "the end") { !remote.isActive }
        #expect(remote.notice?.key == "Stopped listening." && remote.draft.text.isEmpty)
        #expect(await phone.requests().isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A change of the microphone keeps each word of a request [control:voice-microphone-changed-ask]")
    func changeOfTheMicrophoneKeepsTheRequest() async throws {
        let backend = FakeDictationBackend()
        let draft = AskDraft()
        draft.start(with: backend, locale: Locale(identifier: "en-GB")) { true }
        try await waitForClientCondition { draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.holdFinish()
        session.emit(.finalized("Open Notes"))
        session.emit(.interrupted(.microphoneChanged))
        try await waitForClientCondition { draft.phase == .finishing }
        session.releaseFinish(lastWords: "and start a new note")
        try await waitForClientCondition { !draft.isRecording }
        #expect(draft.text == "Open Notes and start a new note")
        #expect(draft.failure == .ended(.microphoneChanged) && backend.totalStarts == 1)
    }

    @Test("Quiet and a finish that hangs end a request and keep its words [control:voice-limits-ask]", arguments: [
        (true, DictationCancellationReason.quiet), (false, .lateWords)
    ])
    func limitsOfARequest(isQuiet: Bool, end: DictationCancellationReason) async throws {
        let clock = ClientManualClock()
        let backend = FakeDictationBackend()
        let draft = AskDraft()
        draft.start(with: backend, locale: Locale(identifier: "en-GB"), rules: .phone(clock)) { true }
        try await waitForClientCondition { draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("Open Notes"))
        try await waitForClientCondition { draft.text == "Open Notes" }
        await clock.waitForSleeps(2)
        if isQuiet {
            clock.advance(by: .seconds(45))
        } else {
            session.holdFinish()
            let stop = Task { await draft.stop() }
            await clock.waitForSleeps(3)
            clock.advance(by: .seconds(3))
            await stop.value
        }
        try await waitForClientCondition { !draft.isRecording }
        #expect(draft.text == "Open Notes")
        #expect(draft.failure == .ended(end))
    }

    @Test("A missing speech file has its name, and no text says that a download failed [control:voice-file-name]")
    func missingFileHasItsName() async throws {
        let backend = FakeDictationBackend()
        backend.setStartError(.needsDownload("en-GB"))
        let draft = AskDraft()
        draft.start(with: backend, locale: Locale(identifier: "en-GB")) { true }
        try await waitForClientCondition { !draft.isRecording }
        #expect(draft.missingLanguage == "en-GB")
        #expect(draft.problem?.key == "%@ needs a download.")
    }

    @Test("A page shows one card for a speech file, from its name to its end [control:voice-file-card]")
    func fileHasOneCard() {
        let en = "en-GB", de = "de-DE"
        #expect(VoiceFile(missing: nil, download: nil) == nil)
        #expect(VoiceFile(missing: nil, download: .asking(de)) == nil)
        #expect(VoiceFile(missing: en, download: nil) == .missing(en))
        #expect(VoiceFile(missing: en, download: .asking(de)) == .missing(en))
        for needed in [nil, en] {
            #expect(VoiceFile(missing: needed, download: .running(en, percent: 40)) == .loading(en, percent: 40))
            #expect(VoiceFile(missing: needed, download: .running(de, percent: 9)) == .loading(de, percent: 9))
            #expect(VoiceFile(missing: needed, download: .failed(en)) == .failed(en))
            #expect(VoiceFile(missing: needed, download: .ready(en)) == .ready(en))
        }
        #expect(VoiceFile(missing: en, download: .failed(de)) == .missing(en))
        #expect(VoiceFile(missing: en, download: .ready(de)) == .missing(en))
    }

    @Test("The card names the file, its progress and its end [control:voice-file-download]")
    func cardOffersTheDownload() async throws {
        let backend = FakeDictationBackend()
        backend.setStartError(.needsDownload("en-GB"))
        let draft = AskDraft()
        draft.start(with: backend, locale: Locale(identifier: "en-GB")) { true }
        try await waitForClientCondition { !draft.isRecording }
        let store = ApprovalFixture.makeConnectedStore()
        func text() async throws -> String {
            try await recognizeRenderedLines(
                in: VoiceHelp(store: store, draft: draft), size: CGSize(width: 390, height: 320), style: .light
            ).map(\.text).joined(separator: " ")
        }
        let first = try await text()
        #expect(first.contains("needs a download") && first.contains("Download"), "\(first)")
        #expect(!first.contains("did not download"), "\(first)")
        #expect(backend.assets.state.withLock(\.downloads).isEmpty)
        store.productivity.dictationDownload = .running("en-GB", percent: 40)
        let running = try await text()
        #expect(running.contains("40%") && running.contains("Stop"), "\(running)")
        store.productivity.dictationDownload = .ready("en-GB")
        let ready = try await text()
        #expect(ready.contains("is ready. Tap to speak."), "\(ready)")
        #expect(backend.openedMicrophoneCount == 0)
    }

    @Test("The Ask page has one microphone and no second name for it [control:voice-one-microphone]")
    func askHasOneMicrophone() async throws {
        let store = ApprovalFixture.makeConnectedStore()
        let composer = AskComposer(store: store, onBack: {}, start: { _, _ in })
        let page = try await recognizeRenderedLines(in: composer, style: .light).map(\.text).joined(separator: " ")
        #expect(page.contains("What should the Mac do?"), "\(page)")
        #expect(!page.contains("Voice Remote") && !page.contains("Start Dictation"), "\(page)")
    }

    @Test("A tap leaves the words in the field, and a hold sends all of them at the lift [control:voice-tap-and-hold]")
    func tapKeepsAndHoldSends() async throws {
        let phone = try await askPhone()
        let (store, voice) = (phone.store, phone.store.voiceRemote)
        let backend = FakeDictationBackend()
        var asked: [String] = []
        func touch(_ touch: MicrophoneTouch) {
            voice.touch(touch, on: store, backend: backend) { words, _ in asked.append(words) }
        }
        voice.open(with: "")
        touch(.tap)
        try await waitForClientCondition { voice.draft.phase == .listening }
        let first = try #require(backend.latestSession)
        first.emit(.finalized("Open Notes"))
        first.emit(.volatile("then"))
        try await waitForClientCondition { voice.draft.shownPartial == " then" }
        #expect(voice.draft.text == "Open Notes")
        first.emit(.finalized("then Search"))
        touch(.tap)
        try await waitForClientCondition { !voice.draft.isRecording }
        #expect(voice.draft.text == "Open Notes then Search" && asked.isEmpty)

        touch(.hold)
        try await waitForClientCondition { voice.draft.phase == .listening }
        #expect(voice.isHeld)
        try #require(backend.latestSession).emit(.finalized("then Preview"))
        touch(.lift)
        try await waitForClientCondition(label: "the request") { !asked.isEmpty }
        #expect(asked == ["Open Notes then Search then Preview"])
        #expect(backend.totalStarts == 2)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "A hold that waits for Allow goes on as a tap, and a short hold opens nothing [control:voice-hold-early-lift]"
    )
    func earlyLift() async throws {
        let phone = try await askPhone()
        let (store, voice) = (phone.store, phone.store.voiceRemote)
        let backend = FakeDictationBackend()
        var asked: [String] = []
        func touch(_ touch: MicrophoneTouch) {
            voice.touch(touch, on: store, backend: backend) { words, _ in asked.append(words) }
        }
        backend.suspendNextStartDuringPreparation()
        touch(.hold)
        await backend.waitUntilPreparationEntered()
        touch(.lift)
        #expect(!voice.isActive && voice.notice?.key == "Hold the microphone while you speak.")
        backend.resumePreparation()
        try await Task.sleep(for: .milliseconds(60))
        #expect(backend.openedMicrophoneCount == 0)

        backend.holdMicrophoneQuestion()
        touch(.hold)
        try await waitForClientCondition(label: "the question") { backend.isMicrophoneQuestionShown }
        touch(.lift)
        backend.answerMicrophoneQuestion(.granted)
        try await waitForClientCondition { voice.draft.phase == .listening }
        try #require(backend.latestSession).emit(.finalized("press Save"))
        touch(.tap)
        try await waitForClientCondition { !voice.draft.isRecording }
        #expect(voice.draft.text == "press Save" && asked.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("The field shows final and tentative words in two colors [control:voice-words-colors]")
    func wordsHaveTwoColors() {
        let shown = SpokenField.shown(final: "Open Notes", tentative: " then")
        #expect(String(shown.characters) == "Open Notes then")
        let palette = KitPalette.standard
        let wanted = [palette.textPrimary, palette.textSecondary].map { $0.color.resolve(in: EnvironmentValues()) }
        #expect(wanted.first != wanted.last)
        #expect(shown.runs.compactMap { $0.swiftUI.foregroundColor?.resolve(in: EnvironmentValues()) } == wanted)
    }

    @Test("A new front app closes the microphone and keeps the request [control:voice-words-stay]")
    func newFrontAppKeepsTheRequest() async throws {
        let phone = try await askPhone()
        let (store, voice) = (phone.store, phone.store.voiceRemote)
        let backend = FakeDictationBackend()
        voice.open(with: "Open Notes")
        voice.touch(.tap, on: store, backend: backend)
        try await waitForClientCondition { voice.draft.phase == .listening }
        try #require(backend.latestSession).emit(.volatile("then Search"))
        try await waitForClientCondition { !voice.draft.partial.isEmpty }
        voice.frontAppChanged(to: "Notes")
        #expect(voice.draft.text == "Open Notes then Search" && !voice.isActive)
        #expect(voice.notice?.key == "%@ is in front now. Check your request.")
        let context = store.askContext
        let display = AskContext(session: context.session, revision: 9, lock: context.lock, blocks: 4)
        voice.contextChanged(from: context, to: display)
        #expect(voice.draft.text == "Open Notes then Search")
        await store.handleScenePhaseChange(.inactive)
        await store.handleScenePhaseChange(.active)
        #expect(voice.draft.text == "Open Notes then Search")
        await store.disconnect(reason: "test complete")
        #expect(voice.draft.text.isEmpty && voice.notice == nil)
    }

    @Test("App Lock deletes the request, and leaving Vetro only closes the microphone [control:voice-words-lock]")
    func appLockDeletesTheRequest() async throws {
        let phone = try await askPhone(.on)
        let (store, voice) = (phone.store, phone.store.voiceRemote)
        let backend = FakeDictationBackend()
        voice.open(with: "Open Notes")
        voice.touch(.tap, on: store, backend: backend)
        try await waitForClientCondition { voice.draft.phase == .listening }
        await store.handleScenePhaseChange(.inactive)
        #expect(!voice.isActive && voice.draft.text == "Open Notes")
        #expect(voice.notice?.key == "You left Vetro, so it stopped listening.")
        await store.handleScenePhaseChange(.background)
        #expect(voice.draft.text.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("With no word, Ask says so and sends no typed text [control:voice-heard-nothing]")
    func askSaysThatItHeardNothing() async throws {
        let phone = try await askPhone()
        let voice = phone.store.voiceRemote
        let backend = FakeDictationBackend()
        var asked: [String] = []
        voice.open(with: "Open Notes")
        voice.touch(.hold, on: phone.store, backend: backend) { words, _ in asked.append(words) }
        try await waitForClientCondition { voice.draft.phase == .listening }
        voice.touch(.lift, on: phone.store, backend: backend)
        try await waitForClientCondition { !voice.draft.isRecording }
        try await Task.sleep(for: .milliseconds(60))
        #expect(voice.notice?.key == "Vetro heard nothing. Tap to try again.")
        #expect(asked.isEmpty && voice.draft.text == "Open Notes")
        await voice.finishListening()
        #expect(voice.draft.text == "Open Notes")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("The question of iOS names typing and asking [control:voice-purpose-text]")
    func purposeTextNamesBothUses() throws {
        let text = try #require(Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String)
        #expect(text.contains("type it on your Mac") && text.contains("ask your Mac for a step"), "\(text)")
        let settings = try String(contentsOf: repositoryFile("Config/Base.xcconfig"), encoding: .utf8)
        let parts = try #require(settings.firstMatch(of: /(?m)^VETRO_PARTS =(.*)$/)).1
        #expect(text.contains("Use as Microphone") == parts.contains("VETRO_WORD_LINE"), "\(text)")
    }
}

private extension AskRequest {
    var isStart: Bool {
        if case .start = self { true } else { false }
    }
}
