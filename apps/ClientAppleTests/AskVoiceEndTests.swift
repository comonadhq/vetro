import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test("A display that changes closes the microphone of Ask with its reason [control:voice-end-display]")
    func changedDisplayGivesItsReason() async throws {
        let phone = try await askPhone()
        let voice = phone.store.voiceRemote
        for (blocks, reason) in [(0, "The Mac display changed. Tap to go on."), (1, nil)] {
            let session = try await listen(on: phone, to: "Open Notes")
            session.emit(.volatile("then Search"))
            try await waitForClientCondition { !voice.draft.partial.isEmpty }
            let now = phone.store.askContext
            voice.contextChanged(from: now, to: AskContext(
                session: now.session, revision: 9, lock: now.lock, blocks: now.blocks + blocks
            ))
            #expect(!voice.isActive && voice.draft.text == "Open Notes then Search")
            #expect(voice.notice?.key == reason)
            voice.forget()
        }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A front app that changes before the first word gives its name [control:voice-end-front-app]")
    func earlyFrontAppGivesItsName() async throws {
        let phone = try await askPhone()
        let voice = phone.store.voiceRemote
        voice.frontAppChanged(to: "Notes")
        #expect(voice.notice == nil)
        _ = try await listen(on: phone)
        voice.frontAppChanged(to: "Notes")
        #expect(!voice.isActive && voice.notice?.key == "%@ is in front now. Check your request.")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A call that also makes Vetro inactive keeps its own reason [control:voice-end-call]")
    func callKeepsItsReason() async throws {
        let phone = try await askPhone()
        let voice = phone.store.voiceRemote
        let session = try await listen(on: phone, to: "Open Notes")
        session.holdFinish()
        session.emit(.interrupted(.microphoneTaken))
        try await waitForClientCondition { voice.draft.phase == .finishing }
        await phone.store.handleScenePhaseChange(.inactive)
        #expect(voice.notice?.key == "A call or another app took the microphone. Tap to go on.")
        #expect(voice.draft.text == "Open Notes")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A stop word into the open microphone stops the work at once [control:voice-halt-open]")
    func haltWordIntoTheMicrophoneStopsTheWork() async throws {
        let phone = try await askPhone()
        let id = try await phone.start("press Save")
        let session = try await listen(on: phone)
        session.emit(.finalized("Pause the music"))
        try await waitForCondition { await phone.requests().contains { $0.id == id && $0.request == .stop } }
        #expect(await phone.requests().count { $0.request.isStart } == 1)
        #expect(!phone.store.voiceRemote.draft.isRecording)
        #expect(phone.store.voiceRemote.notice?.key == "Stopped. Say it again if you meant a control in the app.")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A card closes the open microphone, and a later yes approves nothing [control:voice-card-microphone]")
    func cardClosesTheMicrophone() async throws {
        let phone = try await askPhone()
        let (store, voice) = (phone.store, phone.store.voiceRemote)
        let session = try await listen(on: phone, to: "Open Notes")
        try store.applyApprovalControl(.approvalRequest(.sample()))
        #expect(!voice.draft.isRecording)
        try await waitForClientCondition(label: "the closed microphone") { session.cancelledCount == 1 }
        await voice.handleTranscript("yes", on: store)
        #expect(voice.notice?.key == "Almost. Vetro needs your hand for this.")
        #expect(voice.draft.text == "Open Notes")
        #expect(store.approvalCard?.phase == .asking)
        await store.disconnect(reason: "test complete")
    }

    @Test("A request that does not pass shows its reason one time, below the text [control:voice-one-reason]")
    func refusedRequestHasOneReason() async throws {
        let phone = try await askPhone()
        let voice = phone.store.voiceRemote
        var asked: [String] = []
        for (words, guidance) in [("Search then Share", true), (String(repeating: "word ", count: 200), false)] {
            await voice.handleTranscript(words, on: phone.store, guidance: guidance) { asked.append($0 + "\($1)") }
            #expect(voice.notice == nil)
        }
        #expect(asked.isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Quiet time keeps the last words that still arrive [control:voice-quiet-words]")
    func quietKeepsTheLastWords() async throws {
        let clock = ClientManualClock()
        let backend = FakeDictationBackend()
        let draft = AskDraft()
        draft.start(with: backend, locale: Locale(identifier: "en-GB"), rules: .phone(clock)) { true }
        try await waitForClientCondition { draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.holdFinish()
        session.emit(.finalized("Open Notes"))
        try await waitForClientCondition { draft.text == "Open Notes" }
        await clock.waitForSleeps(2)
        clock.advance(by: .seconds(45))
        try await waitForClientCondition { draft.phase == .finishing }
        try await Task.sleep(for: .milliseconds(30))
        session.releaseFinish(lastWords: "then Search")
        try await waitForClientCondition { !draft.isRecording }
        #expect(draft.text == "Open Notes then Search")
        #expect(draft.failure == .ended(.quiet))
    }

    @Test("The hint is true for each state of the microphone [control:voice-hint]")
    func hintIsTrue() async throws {
        let phone = try await askPhone()
        let store = phone.store
        func page() async throws -> String {
            try await recognizeRenderedLines(
                in: AskComposer(store: store, onBack: {}, start: { _, _ in }), style: .light
            ).map(\.text).joined(separator: " ")
        }
        let ready = try await page()
        #expect(ready.contains("Tap the microphone and speak."), "\(ready)")
        store.productivity.dictationDownload = .running("de-DE", percent: 40)
        let other = try await page()
        #expect(other.contains("Tap the microphone and speak."), "\(other)")
        store.productivity.dictationDownload = .running(store.dictationLocale.identifier(.bcp47), percent: 40)
        let own = try await page()
        #expect(own.contains("You can type your request here."), "\(own)")
        store.productivity.dictationDownload = nil
        store.handleIncomingInputBlock(.screenLocked)
        let blocked = try await page()
        #expect(blocked.contains("You can type your request here."), "\(blocked)")
        await store.disconnect(reason: "test complete")
    }

    private func listen(on phone: AskPhone, to words: String? = nil) async throws -> FakeDictationSession {
        let backend = FakeDictationBackend()
        phone.store.voiceRemote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition { phone.store.voiceRemote.draft.phase == .listening }
        let session = try #require(backend.latestSession)
        if let words {
            session.emit(.finalized(words))
            try await waitForClientCondition { phone.store.voiceRemote.draft.text == words }
        }
        return session
    }
}

private extension AskRequest {
    var isStart: Bool {
        if case .start = self { true } else { false }
    }
}
