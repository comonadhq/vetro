import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

extension DictationSwitchTests {
    @Test("The language key after a stop only changes the language [control:dictation-switch-after-stop]")
    func keyAfterAStop() async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            session.holdFinish()
            let stop = Task { await phone.store.stopDictation() }
            try await phone.waitForTheLastWords()
            phone.store.switchDictationLanguage()
            #expect(phone.store.dictationLanguages.active == "de-DE")
            session.releaseFinish()
            await stop.value
            try await Task.sleep(for: .milliseconds(50))
            #expect(phone.backend.totalStarts == 1)
            #expect(!phone.store.isDictationActive)
        }
    }

    @Test("A new dictation uses no word of the one before [control:dictation-switch-space-fresh]")
    func newDictationStartsWithNoOldWord() async throws {
        try await withDictation { phone in
            await phone.store.toggleDictation()
            try #require(phone.backend.latestSession).emit(.finalized("hello"))
            #expect(await phone.dictated(1) == ["hello"])
            await phone.store.toggleDictation()
            await phone.store.toggleDictation()
            phone.store.switchDictationLanguage()
            try await phone.waitForSessions(3)
            try #require(phone.backend.latestSession).emit(.finalized("Hallo"))
            #expect(await phone.dictated(2) == ["hello", "Hallo"])
        }
    }

    @Test("A stop during a change still sends the last words [control:dictation-switch-stop-text]")
    func stopDuringAChangeKeepsTheLastWords() async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            session.holdFinish()
            phone.store.switchDictationLanguage()
            try await phone.waitForTheLastWords()
            let stop = Task { await phone.store.stopDictation() }
            try await Task.sleep(for: .milliseconds(20))
            session.releaseFinish(lastWords: "hello")
            #expect(await phone.dictated(1) == ["hello"])
            try await waitForClientCondition(label: "the end of dictation") { !phone.store.isDictationActive }
            await stop.value
            #expect(phone.backend.totalStarts == 1)
        }
    }

    @Test("Each text gets the space rule of its own language [control:dictation-switch-space-language]")
    func textKeepsTheRuleOfItsLanguage() async throws {
        try await withDictation(languages: ["en-US", "ja-JP"]) { phone in
            await phone.store.startDictation()
            try #require(phone.backend.latestSession).emit(.finalized("hello"))
            #expect(await phone.dictated(1) == ["hello"])
            phone.store.switchDictationLanguage()
            try await phone.waitForSessions(2)
            let japanese = try #require(phone.backend.latestSession)
            japanese.holdFinish()
            phone.store.switchDictationLanguage()
            japanese.releaseFinish(lastWords: "こんにちは")
            #expect(await phone.dictated(2) == ["hello", "こんにちは"])
        }
    }
}
