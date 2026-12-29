import Foundation

public struct SpokenEntry: Equatable, Sendable {
    struct Split: Equatable, Sendable {
        let text: String
        let place: String
        let isLoose: Bool
    }

    public let body: String
    public let isDefinite: Bool
    let splits: [Split]

    public init?(_ request: String) {
        let said = Self.withoutOpening(request.trimmingCharacters(in: .whitespacesAndNewlines))
        if let whole = said.wholeMatch(of: /dictate “([^”]+)”/.ignoresCase()) {
            self.init(body: String(whole.1), verb: "type")
        } else if !said.contains(where: { letter in Vocabulary.quotes.contains { $0.0 == letter } }),
                  let entry = Self.verbFirst(said) ?? Self.fieldFirst(said) ?? Self.unspaced(said) {
            guard !Self.isPlaceholder(entry.likelyText) else { return nil }
            self = entry
        } else {
            return nil
        }
    }

    public func text(for field: String) -> String? {
        let name = Self.key(field)
        guard !name.isEmpty else { return nil }
        return splits.first { Self.key($0.place) == name }?.text
    }

    public var named: (text: String, field: String)? {
        guard splits.count == 1, let split = splits.first, split.text == body else { return nil }
        return (split.text, split.place.replacing(/[ ](?:field|box|filled)$/.ignoresCase(), with: ""))
    }

    public var likelyText: String {
        guard let split = splits.first, !split.isLoose,
              split.place.split(separator: " ").count <= 4 else { return body }
        return split.text
    }

    private init(body: String, isDefinite: Bool, splits: [Split]) {
        self.body = body
        self.isDefinite = isDefinite
        self.splits = splits
    }

    private init(body: String, verb: String) {
        let connector = /[ ]+(in ?to|in|to|on|under|en|dans|nel|nella|em|na|im|ins|and (?:to|2|two))[ ]+/
        var splits: [Split] = []
        var hasPlace = false
        for match in body.matches(of: connector.ignoresCase()) {
            let text = String(body[..<match.range.lowerBound])
            let place = String(body[match.range.upperBound...])
            guard !text.isEmpty, !place.isEmpty else { continue }
            let isLoose = !["in", "into", "in to", "en", "dans", "nel", "nella", "em", "na", "im", "ins"]
                .contains(match.1.lowercased())
            hasPlace = hasPlace || !isLoose
            splits.append(Split(text: text, place: place, isLoose: isLoose))
        }
        let always = ["type", "dictate", "tippe", "escribe", "ecris", "scrivi", "escreva", "digite", "digita"]
        let known = ["write", "enter", "insert", "schreibe", "gib", "saisis", "inserisci", "introduce"]
        self.init(
            body: body,
            isDefinite: always.contains(verb) || known.contains(verb) && hasPlace,
            splits: splits.reversed()
        )
    }

    private static func verbFirst(_ said: String) -> Self? {
        let verbs = """
        type dictate write right enter insert put add tippe schreibe gib escribe introduce ecris saisis scrivi
        inserisci escreva digite digita
        """.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let match = said.prefixMatch(of: /(\p{L}+)[ ]+/) else { return nil }
        let verb = AskWords.fold(String(match.1))
        let body = String(said[match.range.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard verbs.contains(verb), !body.isEmpty else { return nil }
        let entry = Self(body: body, verb: verb)
        return entry.isDefinite || !entry.splits.isEmpty ? entry : nil
    }

    private static func fieldFirst(_ said: String) -> Self? {
        let into = /(?:in|into|under) (?:the )?(.+?),? (?:type|write|enter|put|add) (.+)/
        let fill = /(?:fill(?: in)?|feel|set) (?:(?:the|that) )?(.+?) (?:with|to) (.+)/
        let within = /(?:fill(?: in)?|feel) (?:(?:the|that) )?(.+?) with(in .+)/
        let filled = /(?:fill(?: in)?|feel|set) (?:(?:the|that) )?(.+?) (?:field|filled) (?:with|to|within) .+/
        guard let match = said.wholeMatch(of: into.ignoresCase()) ?? said.wholeMatch(of: within.ignoresCase())
            ?? said.wholeMatch(of: fill.ignoresCase()) else { return nil }
        let text = withoutLastStop(String(match.2))
        return Self(
            body: text,
            isDefinite: said.wholeMatch(of: filled.ignoresCase()) != nil,
            splits: [Split(text: text, place: String(match.1), isLoose: false)]
        )
    }

    private static func unspaced(_ said: String) -> Self? {
        let japanese = /(.+?)に(.+?)(?:と|を)(?:入力|書いて|記入).*/
        let chinese = /(?:请)?在(.+?)(?:中|里面|里)?(?:输入|填写|写入|輸入|填寫)(.+)/
        let korean = /(.+?)에 (.+?)(?:이라고|라고|을|를)? ?(?:입력|써|적어).*/
        guard let match = said.wholeMatch(of: japanese) ?? said.wholeMatch(of: chinese)
            ?? said.wholeMatch(of: korean) else { return nil }
        let text = withoutLastStop(String(match.2))
        return Self(body: text, isDefinite: false, splits: [Split(text: text, place: String(match.1), isLoose: false)])
    }

    private static func isPlaceholder(_ text: String) -> Bool {
        AskWords.fold(text).wholeMatch(of: /(?:(?:some|my|the|a) )?(?:text|words|something|draft|message)/) != nil
    }

    public static func withoutAddedStop(_ request: String) -> String {
        guard request.last == ".", let entry = SpokenEntry(request), entry.named != nil, entry.body.last != "." else {
            return request
        }
        return String(request.dropLast())
    }

    private static func withoutOpening(_ said: String) -> String {
        said.replacing(/^(?:(?:please|could you|can you|would you)[, ]+)+/.ignoresCase(), with: "")
    }

    public static func withoutLastStop(_ text: String) -> String {
        guard let last = text.last, ".。".contains(last), text.dropLast().allSatisfy({ !".。!?".contains($0) }),
              text.split(separator: " ").count < 4 else { return text }
        return String(text.dropLast())
    }

    private static func key(_ name: String) -> String {
        let words = AskWords.split(AskWords.fold(name))
        let place = words.first == "the" && words.count > 1 ? words.dropFirst() : words[...]
        return (["field", "box", "filled"].contains(place.last) && place.count > 1 ? place.dropLast() : place).joined()
    }
}
