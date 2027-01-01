import CoreProtocol
import Foundation

struct EarResult: Equatable, Sendable {
    let start: TimeInterval
    let end: TimeInterval
    let text: String
    let isFinal: Bool
}

// SpeechAnalyzer.finalize(through:) cuts at the last sound that it got, not at the named time. So a cut that comes
// after a person speaks on splits a word, and only a pause can close a sentence.
struct EarPauses: Equatable, Sendable {
    static let shortest: TimeInterval = 0.3
    static let steadyText: TimeInterval = 0.7

    private(set) var isQuiet = false
    private var isLoudRoom = false
    private var floor = 0.001
    private var soundEnd: TimeInterval?
    private var textChange: TimeInterval?

    mutating func hear(loudness: Double, until time: TimeInterval) {
        let isSound = loudness > max(0.004, floor * 3)
        if isSound {
            soundEnd = time
            isLoudRoom = textChange.map { time - $0 >= Self.steadyText } ?? false
            isQuiet = isLoudRoom
        } else {
            floor = min(0.012, floor * 0.94 + loudness * 0.06)
            isQuiet = isQuiet || soundEnd.map { time - $0 >= Self.shortest } ?? false
        }
    }

    mutating func textChanged(at time: TimeInterval?) {
        textChange = time
        if isLoudRoom { (isQuiet, isLoudRoom) = (false, false) }
    }
}

struct EarSentences: Equatable, Sendable {
    private struct Closing: Equatable {
        let sentence: UInt32?
        let said: String
        let live: String
        let end: TimeInterval
    }

    private static let slack: TimeInterval = 0.3

    let language: String
    private(set) var sentence: UInt32 = 1
    private(set) var live = ""
    private(set) var newest = ""
    private var said = ""
    private var closing: Closing?

    init(language: String) {
        self.language = language
    }

    var isWaitingForAFinalResult: Bool {
        closing != nil || !live.isEmpty
    }

    mutating func hear(_ result: EarResult) -> [HeardWords] {
        newest = result.isFinal ? "" : result.text
        guard let closing else {
            if result.isFinal {
                (said, live) = (join(said, result.text), "")
            } else {
                live = result.text
            }
            return words(sentence, join(said, live))
        }
        guard result.isFinal else {
            return []
        }
        self.closing = nil
        let hasNewWords = result.end > closing.end + Self.slack
        let found = Self.end(of: closing.live, in: result.text)
        guard let old = closing.sentence else {
            said = found.map { hasNewWords ? String(result.text[$0...]) : "" } ?? ""
            return words(sentence, said)
        }
        guard hasNewWords else {
            return words(old, join(closing.said, result.text), isFinal: true)
        }
        let end = found ?? result.text.startIndex
        said = String(result.text[end...])
        let before = join(closing.said, String(result.text[..<end]))
        return words(old, before, isFinal: true) + words(sentence, said)
    }

    private static func end(of live: String, in text: String) -> String.Index? {
        let wanted = plainWords(in: live).map(\.word).joined()
        var heard = ""
        for (word, end) in plainWords(in: text) where heard != wanted {
            heard += word
            if heard == wanted { return text[end...].firstIndex { !$0.isPunctuation } ?? text.endIndex }
        }
        return nil
    }

    private static func plainWords(in text: String) -> [(word: String, end: String.Index)] {
        var words: [(String, String.Index)] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
            let plain = word?.folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: nil
            )
            if let plain { words.append((plain, range.upperBound)) }
        }
        return words
    }

    mutating func cut(to next: UInt32, at time: TimeInterval, inAPause isQuiet: Bool) -> [HeardWords] {
        guard next > sentence else {
            return []
        }
        let (old, text) = (sentence, said)
        (sentence, said) = (next, "")
        guard closing == nil else {
            return []
        }
        guard isQuiet, !live.isEmpty else {
            return words(old, text, isFinal: true) + words(next, live)
        }
        closing = Closing(sentence: old, said: text, live: live, end: time)
        live = ""
        return []
    }

    mutating func drop(to next: UInt32, at time: TimeInterval, inAPause isQuiet: Bool) {
        guard next > sentence else {
            return
        }
        if isWaitingForAFinalResult {
            closing = Closing(sentence: nil, said: "", live: isQuiet && closing == nil ? live : "", end: time)
        }
        (sentence, said, live) = (next, "", "")
    }

    mutating func finish() -> [HeardWords] {
        defer { (said, live, closing) = ("", "", nil) }
        if let closing {
            return closing.sentence.map { words($0, join(closing.said, closing.live), isFinal: true) } ?? []
        }
        let text = join(said, live)
        return text.isEmpty ? [] : words(sentence, text, isFinal: true)
    }

    private func join(_ first: String, _ second: String) -> String {
        first + DictationLanguages.spaced(second, after: first.last, in: language)
    }

    private func words(_ sentence: UInt32, _ text: String, isFinal: Bool = false) -> [HeardWords] {
        let plain = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isFinal || !plain.isEmpty else {
            return []
        }
        return HeardWords(sentence: sentence, hearing: plain, isFinal: isFinal).map { [$0] } ?? []
    }
}

extension DictationCatalog {
    enum EarLanguage: Equatable, Sendable {
        case installed(String)
        case needsDownload(String)
        case unknown
    }

    func earLanguage(for wanted: String) -> EarLanguage {
        let code = Locale(identifier: wanted).language.languageCode
        let variants = supported.filter { Locale(identifier: $0).language.languageCode == code }
        if installed.contains(wanted) {
            return .installed(wanted)
        }
        let ready = variants.filter(installed.contains)
        if let variant = ready.first(where: { $0 == phoneLanguage }) ?? ready.min() {
            return .installed(variant)
        }
        return (variants.contains(wanted) ? wanted : variants.min()).map(EarLanguage.needsDownload) ?? .unknown
    }
}
