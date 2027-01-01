import Foundation

enum PhoneDraft: Equatable {
    case none
    case returning
    case kept(Set<String>)

    private static let joints: Set = ["and", "then"]

    mutating func note(_ text: String) {
        if self == .returning, !text.isEmpty {
            self = .kept(Self.words(in: text))
        }
    }

    func isPart(of text: String) -> Bool {
        switch self {
        case .none: false
        case .returning: true
        case let .kept(words): !words.isDisjoint(with: Self.words(in: text))
        }
    }

    private static func words(in text: String) -> Set<String> {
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
