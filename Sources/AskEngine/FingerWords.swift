struct FingerWords: Sendable {
    enum Group: CaseIterable {
        case send
        case delete
        case pay
        case publish
        case install
        case signOut
        case secret
    }

    let code: String
    let groups: [Group: String]
    let wholeNames: String
    let inQuestions: String
    let confirming: String
    let goingOn: String

    static let all = [
        english, german, spanish, french, italian, portuguese, japanese, korean, chinese
    ]

    static let risky = TermTable(all.flatMap(\.groups.values))
    static let riskyInQuestions = TermTable(all.flatMap(\.groups.values) + all.map(\.inQuestions))
    static let riskyNames = TermTable(all.map(\.wholeNames))
    static let confirms = TermTable(all.map(\.confirming))
    static let goesOn = TermTable(all.map(\.goingOn))
}

struct TermTable: Sendable {
    private let phrases: Set<String>
    private let unspaced: [String]
    private let mostWords: Int

    init(_ lists: [String]) {
        let terms = lists.flatMap { $0.split(separator: ";") }.map { AskWords.fold(String($0)) }
        let words = terms.map(AskWords.split).filter { !$0.isEmpty }
        phrases = Set(words.map { $0.joined(separator: " ") })
        unspaced = words.map { $0.joined(separator: " ") }.filter(Vocabulary.isUnspaced)
        mostWords = words.map(\.count).max() ?? 0
    }

    func isIn(_ text: String) -> Bool {
        let folded = AskWords.fold(text)
        let words = AskWords.split(folded)
        return unspaced.contains(where: folded.contains) || words.indices.contains { start in
            (1 ... max(mostWords, 1)).contains { count in
                start + count <= words.count
                    && phrases.contains(words[start ..< start + count].joined(separator: " "))
            }
        }
    }

    func isWhole(_ text: String) -> Bool {
        phrases.contains(AskWords.split(AskWords.fold(text)).joined(separator: " "))
    }
}
