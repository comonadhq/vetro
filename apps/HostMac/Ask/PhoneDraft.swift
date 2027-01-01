import Commander
import Foundation

enum PhoneDraft: Equatable {
    case none
    case returning(except: Set<String>)
    case kept(Set<String>)

    private static let joints: Set = ["and", "then"]

    mutating func note(_ text: String) {
        if case let .returning(hand) = self, !text.isEmpty {
            self = .kept(Self.words(in: text).subtracting(hand))
        }
    }

    func isPart(of text: String) -> Bool {
        Self.words(in: text).contains(where: holds)
    }

    func holds(_ word: String) -> Bool {
        switch self {
        case .none: false
        case let .returning(hand): !hand.contains(word)
        case let .kept(words): words.contains(word)
        }
    }

    static func words(in text: String) -> Set<String> {
        var words: Set<String> = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, _ in
            if let word {
                words.insert(word.folding(
                    options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    locale: nil
                ))
            }
        }
        return words.subtracting(joints)
    }
}

struct PhoneMemory: Equatable {
    static let longest = Conversation.longestPause

    private var marks: [Int: ContinuousClock.Instant] = [:]

    mutating func hear(_ words: Set<String>, at now: ContinuousClock.Instant = .now) {
        marks = marks.filter { $0.value > now }
        for word in words { marks[word.hashValue] = now + Self.longest }
    }

    mutating func use(_ text: String, at now: ContinuousClock.Instant = .now) {
        hear(PhoneDraft.words(in: text).filter { knows($0, at: now) }, at: now)
    }

    func isPart(of text: String, at now: ContinuousClock.Instant = .now) -> Bool {
        PhoneDraft.words(in: text).contains { knows($0, at: now) }
    }

    func isAll(of text: String, at now: ContinuousClock.Instant = .now) -> Bool {
        PhoneDraft.words(in: text).allSatisfy { knows($0, at: now) }
    }

    func knows(_ word: String, at now: ContinuousClock.Instant = .now) -> Bool {
        marks[word.hashValue].map { $0 > now } ?? false
    }
}

extension DesktopTalk {
    func rememberPhone(_ text: String) {
        let words = PhoneDraft.words(in: text)
        phoneMemory.hear(words)
        handWords.subtract(words)
    }

    func noteHandWords(in text: String) {
        handWords = PhoneDraft.words(in: text).filter { !phoneDraft.holds($0) && !phoneMemory.knows($0) }
    }

    func rememberPhone(_ steps: [String], readFrom said: String) {
        if isHeardByPhone, phoneMemory.isAll(of: said) {
            rememberPhone(steps.joined(separator: " "))
        }
    }

    func endPhoneDraft() {
        if case let .kept(words) = phoneDraft { phoneMemory.hear(words) }
        phoneDraft = .none
    }
}
