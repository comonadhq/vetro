import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The long ear of a lent iPhone")
struct EarSentencesTests {
    @Test("A cut in a pause waits for the final words and gives them to the old sentence [control:ear-cut]")
    func cutInAPause() throws {
        var ear = EarSentences(language: "en-US")
        #expect(try ear.hear(live(0, 1.2, "Open note")) == [words(1, "Open note")])
        #expect(try ear.hear(live(0, 1.4, "Open notes")) == [words(1, "Open notes")])
        #expect(ear.isWaitingForAFinalResult)
        #expect(ear.cut(to: 2, at: 1.8, inAPause: true).isEmpty)
        #expect(ear.hear(live(0, 1.4, "Open notes")).isEmpty)
        #expect(try ear.hear(final(0, 1.8, "Open Notes")) == [words(1, "Open Notes", isFinal: true)])
        #expect(!ear.isWaitingForAFinalResult)
        #expect(try ear.hear(live(1.8, 2.6, " put")) == [words(2, "put")])
    }

    @Test("Words after the pause go to the new sentence, also when the cut comes late [control:ear-late-cut]")
    func lateCut() throws {
        var ear = EarSentences(language: "en-US")
        _ = ear.hear(live(0, 1.4, "Open notes"))
        #expect(try ear.hear(final(0, 1.7, "Open Notes")) == [words(1, "Open Notes")])
        #expect(try ear.hear(live(1.7, 2.4, " put it")) == [words(1, "Open Notes put it")])
        #expect(try ear.cut(to: 2, at: 2.5, inAPause: false) == [
            words(1, "Open Notes", isFinal: true), words(2, "put it")
        ])
        #expect(try ear.hear(final(1.7, 3.2, " put it left")) == [words(2, "put it left")])
    }

    @Test("A cut in the middle of a sentence loses no word and splits none [control:ear-early-cut]")
    func earlyCut() throws {
        var ear = EarSentences(language: "en-US")
        _ = ear.hear(live(0, 1.4, "Open Calendar"))
        #expect(try ear.cut(to: 2, at: 1.7, inAPause: false) == [
            words(1, "", isFinal: true), words(2, "Open Calendar")
        ])
        #expect(try ear.hear(live(0, 2.2, "Open Calendar and put")) == [words(2, "Open Calendar and put")])
        #expect(try ear.hear(final(0, 3, "Open Calendar and put it left")) == [words(
            2,
            "Open Calendar and put it left"
        )])
        #expect(try ear.cut(to: 3, at: 3.4, inAPause: true) == [words(
            2,
            "Open Calendar and put it left",
            isFinal: true
        )])
    }

    @Test("Words that start while a sentence closes go to the next one [control:ear-late-final]")
    func finalResultWithNewWords() throws {
        var ear = EarSentences(language: "en-US")
        _ = ear.hear(live(0, 1.4, "Open notes"))
        #expect(ear.cut(to: 2, at: 1.8, inAPause: true).isEmpty)
        #expect(try ear.hear(final(0, 3.0, "Open notes put it left")) == [
            words(1, "Open notes", isFinal: true), words(2, "put it left")
        ])
    }

    @Test("A final result with other letters says no instruction two times [control:ear-same-words]", arguments: [
        ("en-US", "Open notes", "Open Notes and put it left", "Open Notes", "and put it left"),
        ("en-US", "open notes", "Open Notes. Put it left.", "Open Notes.", "Put it left."),
        ("es-ES", "abre notas", "Abre Notas. ¿Qué hora es?", "Abre Notas.", "¿Qué hora es?"),
        ("fr-FR", "Ouvre reglages", "Ouvre Réglages puis Notes", "Ouvre Réglages", "puis Notes"),
        ("ja-JP", "メモを開いて", "メモを開いて。左に置いて", "メモを開いて。", "左に置いて"),
        ("en-US", "Open note", "Open Notes and put it left", "", "Open Notes and put it left"),
        ("en-US", "Open tab two", "Open tab 2 and close it", "", "Open tab 2 and close it")
    ])
    func finalResultWithOtherLetters(
        language: String, said: String, heard: String, first: String, second: String
    ) throws {
        var ear = EarSentences(language: language)
        _ = ear.hear(live(0, 1.4, said))
        #expect(ear.cut(to: 2, at: 1.8, inAPause: true).isEmpty)
        #expect(try ear.hear(final(0, 3.0, heard)) == [words(1, first, isFinal: true), words(2, second)])
        #expect(try ear.cut(to: 3, at: 3.4, inAPause: true) == [words(2, second, isFinal: true)])
    }

    @Test("A sentence can hold more than one pause, and an old number cuts nothing [control:ear-old-number]")
    func pausesInsideASentence() throws {
        var ear = EarSentences(language: "en-US")
        _ = ear.hear(final(0, 1.6, "Open Notes"))
        #expect(try ear.hear(final(1.6, 3.2, "and put it left")) == [words(1, "Open Notes and put it left")])
        #expect(ear.cut(to: 1, at: 3.4, inAPause: true).isEmpty)
        #expect(try ear.cut(to: 2, at: 3.4, inAPause: true) == [
            words(1, "Open Notes and put it left", isFinal: true)
        ])
        #expect(ear.cut(to: 2, at: 3.5, inAPause: true).isEmpty)
        #expect(try ear.cut(to: 3, at: 3.6, inAPause: true) == [words(2, "", isFinal: true)])
    }

    @Test("Words that the Mac dropped come back in no later sentence [control:ear-drop]", arguments: [true, false])
    func droppedWordsStayAway(inAPause: Bool) throws {
        var ear = EarSentences(language: "en-US")
        _ = ear.hear(final(0, 1, "Open"))
        _ = ear.hear(live(1, 1.6, "Notes"))
        ear.drop(to: 2, at: 1.8, inAPause: inAPause)
        #expect(ear.isWaitingForAFinalResult)
        #expect(ear.hear(live(1, 2.4, "Notes scroll down")).isEmpty)
        #expect(ear.live.isEmpty && ear.newest == "Notes scroll down")
        #expect(try ear.hear(final(1, 3, "Notes scroll down")) == (inAPause ? [words(2, "scroll down")] : []))
        #expect(!ear.isWaitingForAFinalResult)
        #expect(try ear.hear(live(3, 3.6, "Next Page")) == [words(2, inAPause ? "scroll down Next Page" : "Next Page")])
    }

    @Test("A drop also takes the words of a cut that had no final text yet [control:ear-drop-cut]")
    func dropAfterACut() {
        var ear = EarSentences(language: "en-US")
        _ = ear.hear(live(0, 1, "Open Notes"))
        _ = ear.cut(to: 2, at: 1.4, inAPause: true)
        ear.drop(to: 3, at: 1.6, inAPause: true)
        ear.drop(to: 3, at: 1.7, inAPause: true)
        #expect(ear.hear(final(0, 3, "Open Notes and Mail")).isEmpty)
        _ = ear.hear(live(3, 4, "Stop"))
        ear.drop(to: 4, at: 4.4, inAPause: true)
        #expect(ear.finish().isEmpty)
    }

    @Test("The last words leave one time, and a language with no spaces gets none [control:ear-finish]")
    func finishGivesTheLastWords() throws {
        var ear = EarSentences(language: "ja-JP")
        _ = ear.hear(final(0, 1, "メモを"))
        _ = ear.hear(live(1, 2, "開いて"))
        #expect(try ear.finish() == [words(1, "メモを開いて", isFinal: true)])
        #expect(ear.finish().isEmpty)
        var closing = EarSentences(language: "en-US")
        _ = closing.hear(live(0, 1, "Stop"))
        _ = closing.cut(to: 2, at: 1.4, inAPause: true)
        #expect(try closing.finish() == [words(1, "Stop", isFinal: true)])
    }

    @Test("Only 0.3 quiet seconds after a sound are a pause [control:ear-pause]")
    func pausesNeedASoundBefore() {
        var pauses = EarPauses()
        pauses.hear(loudness: 0.0005, until: 1)
        #expect(!pauses.isQuiet)
        pauses.hear(loudness: 0.1, until: 1.5)
        pauses.hear(loudness: 0.0005, until: 1.7)
        #expect(!pauses.isQuiet)
        pauses.hear(loudness: 0.1, until: 2)
        pauses.hear(loudness: 0.0005, until: 2.35)
        #expect(pauses.isQuiet)
        pauses.textChanged(at: 2.4)
        pauses.hear(loudness: 0.0005, until: 5)
        #expect(pauses.isQuiet)
        pauses.hear(loudness: 0.1, until: 5.1)
        #expect(pauses.isQuiet == (5.1 - 2.4 >= EarPauses.steadyText))
        pauses.textChanged(at: nil)
        pauses.hear(loudness: 0.1, until: 5.2)
        #expect(!pauses.isQuiet)
    }

    @Test("In a loud room, words that stay the same are a pause until they change [control:ear-loud-room]")
    func steadyWordsArePausesInALoudRoom() {
        var pauses = EarPauses()
        pauses.hear(loudness: 0.1, until: 1)
        pauses.textChanged(at: 1)
        pauses.hear(loudness: 0.1, until: 1.6)
        #expect(!pauses.isQuiet)
        pauses.hear(loudness: 0.1, until: 1.7)
        #expect(pauses.isQuiet)
        pauses.textChanged(at: 1.8)
        #expect(!pauses.isQuiet)
        pauses.hear(loudness: 0.1, until: 1.9)
        #expect(!pauses.isQuiet)
    }

    @Test("An installed variant of the language of the Mac needs no download [control:ear-language]")
    func installedVariantIsGood() {
        let catalog = DictationCatalog(
            supported: ["de-DE", "en-AU", "en-GB", "en-US", "fr-FR"],
            installed: ["en-GB", "en-AU"],
            phoneLanguage: "en-GB"
        )
        #expect(catalog.earLanguage(for: "en-AU") == .installed("en-AU"))
        #expect(catalog.earLanguage(for: "en-US") == .installed("en-GB"))
        #expect(catalog.earLanguage(for: "de-DE") == .needsDownload("de-DE"))
        #expect(catalog.earLanguage(for: "de-AT") == .needsDownload("de-DE"))
        #expect(catalog.earLanguage(for: "sw-KE") == .unknown)
    }

    private func live(_ start: TimeInterval, _ end: TimeInterval, _ text: String) -> EarResult {
        EarResult(start: start, end: end, text: text, isFinal: false)
    }

    private func final(_ start: TimeInterval, _ end: TimeInterval, _ text: String) -> EarResult {
        EarResult(start: start, end: end, text: text, isFinal: true)
    }

    private func words(_ sentence: UInt32, _ text: String, isFinal: Bool = false) throws -> HeardWords {
        try HeardWords(sentence: sentence, text: text, isFinal: isFinal)
    }
}
