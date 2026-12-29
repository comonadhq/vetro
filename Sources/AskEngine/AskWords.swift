import CoreProtocol
import Foundation

struct AskWords: Equatable {
    let words: [String]
    let typedText: String?

    init(_ request: String) {
        let quoted = Self.takeQuotedText(from: request)
        let typed = quoted.flatMap { quoted in
            let rest = Self.fold(quoted.rest)
            let put = /^\s*(?:(?:please|could you|can you|would you)[, ]+)?put +in(?:to)? +\S/
            return Vocabulary.contains(Vocabulary.typing, in: rest) || rest.contains(put) ? quoted : nil
        }
        let folded = Self.fold(typed?.rest ?? request)
        words = Self.withoutPortugueseArticles(Self.split(folded))
        typedText = typed?.text
    }

    func wish(for control: ScreenControl) -> AskAction {
        if control.kind == .onOffSwitch, let command = ControlCommand.interpret(self),
           let enabled = command.switchState, command.matches(control) {
            return enabled ? .turnOn : .turnOff
        }
        if control.kind == .onOffSwitch, typedText == nil, isHalting { return .turnOff }
        return wish(for: control.name)
    }

    func wish(for name: String) -> AskAction {
        if let typedText {
            return .type(typedText)
        }
        let (before, after) = words(around: name)
        let parts = [before, after].map { $0.joined(separator: " ") }
        func says(_ terms: [String]) -> Bool {
            parts.contains { Vocabulary.contains(terms, in: $0) }
        }
        guard !says(Vocabulary.pressing) else {
            return .press
        }
        let particles = particles(before: before, after: after)
        let isOn = says(Vocabulary.turnOn) || particles.contains(where: Vocabulary.on.contains)
        let isOff = says(Vocabulary.turnOff) || particles.contains(where: Vocabulary.off.contains)
        return isOn == isOff ? .press : isOn ? .turnOn : .turnOff
    }

    var isStop: Bool {
        !words.isEmpty && words.allSatisfy { Vocabulary.stop.contains($0) }
    }

    var isHalting: Bool {
        let said = words.drop { ["please", "could", "can", "would", "you", "bitte"].contains($0) }
        guard let first = said.first else { return false }
        return Vocabulary.halting.contains(first)
            || Vocabulary.unspacedHalting.contains { words.joined().contains($0) }
    }

    static func begins(_ name: String) -> Bool {
        let folded = fold(name)
        return split(folded).first.map(Vocabulary.beginning.contains) == true
            || Vocabulary.unspacedBeginning.contains { folded.contains($0) }
    }

    var isRefusal: Bool {
        words.prefix(3).contains { Vocabulary.not.contains($0) }
            || Vocabulary.contains(Vocabulary.not.filter(Vocabulary.isUnspaced), in: words.joined(separator: " "))
    }

    func namesExactly(_ name: String) -> Bool {
        let wanted = Self.split(Self.fold(name))
        if !wanted.isEmpty, let start = Self.position(of: wanted, in: words) {
            let rest = words[..<start] + words[(start + wanted.count)...]
            if rest.allSatisfy(Vocabulary.fillers.contains) {
                return true
            }
        }
        return Self.isWholeInUnspacedText(name, words: words)
    }

    func slips(to name: String) -> Int? {
        let wanted = Array(Self.split(Self.fold(name)).joined())
        let said = Array(words.filter { !Vocabulary.fillers.contains($0) }.joined())
        guard wanted.count >= 6, said.count >= 6, !Vocabulary.isUnspaced(name) else { return nil }
        let most = wanted.count >= 10 ? 2 : 1
        guard abs(wanted.count - said.count) <= most else { return nil }
        var row = Array(0 ... said.count)
        for (index, letter) in wanted.enumerated() {
            var next = [index + 1]
            for (place, other) in said.enumerated() {
                next.append(min(row[place + 1] + 1, next[place] + 1, row[place] + (letter == other ? 0 : 1)))
            }
            row = next
        }
        return row.last.flatMap { $0 <= most ? $0 : nil }
    }

    static func lengths(of name: String) -> (full: Int, withoutFillers: Int) {
        let words = split(fold(name))
        guard Vocabulary.isUnspaced(name) else {
            return (words.count, words.count { !Vocabulary.fillers.contains($0) })
        }
        let whole = words.joined()
        return (whole.count, withoutUnspacedFillers(whole).count)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    static func split(_ folded: String) -> [String] {
        folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private func particles(before: [String], after: [String]) -> [String] {
        let rest = before + after.drop { $0 == "switch" }
        let verbs = rest.indices.filter { Vocabulary.switching[rest[$0]] != nil }
        if let verb = verbs.first {
            let next = before.dropFirst(verb + 1).first
            if let next, verbs.count == 1, Vocabulary.english.contains(next) {
                return [next]
            }
            return rest[verb...].filter { Vocabulary.switching[rest[verb]]?.contains($0) == true }
        }
        let isNameUnknown = before == words
        let bare = rest.dropFirst(isNameUnknown ? 1 : 0).filter { !Vocabulary.polite.contains($0) }
        return bare.count == 1 ? bare : []
    }

    private func words(around name: String) -> (before: [String], after: [String]) {
        let wanted = Self.split(Self.fold(name))
        if !wanted.isEmpty, let start = Self.position(of: wanted, in: words) {
            return (Array(words[..<start]), Array(words[(start + wanted.count)...]))
        }
        let whole = wanted.joined()
        guard Vocabulary.isUnspaced(whole) else {
            return (words, [])
        }
        return (words.map { $0.replacingOccurrences(of: whole, with: " ") }, [])
    }

    private static func withoutPortugueseArticles(_ words: [String]) -> [String] {
        words.enumerated().filter { index, word in
            !Vocabulary.portugueseArticles.contains(word) || index == 0
                || !Vocabulary.portugueseVerbs.contains(words[index - 1])
        }.map(\.element)
    }

    private static func position(of wanted: [String], in words: [String]) -> Int? {
        guard words.count >= wanted.count else {
            return nil
        }
        return (0 ... words.count - wanted.count).first { Array(words[$0 ..< $0 + wanted.count]) == wanted }
    }

    private static func isWholeInUnspacedText(_ name: String, words: [String]) -> Bool {
        let request = words.joined()
        let wanted = split(fold(name)).joined()
        guard !wanted.isEmpty, Vocabulary.isUnspaced(request), let range = request.range(of: wanted) else {
            return false
        }
        return withoutUnspacedFillers(request.replacingCharacters(in: range, with: " ")).allSatisfy(\.isWhitespace)
    }

    private static func withoutUnspacedFillers(_ text: String) -> String {
        Vocabulary.unspacedFillers.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
    }

    private static func takeQuotedText(from request: String) -> (rest: String, text: String)? {
        guard let start = request.firstIndex(where: { letter in Vocabulary.quotes.contains { $0.0 == letter } }),
              let close = Vocabulary.quotes.first(where: { $0.0 == request[start] })?.1,
              let end = request.lastIndex(of: close), request.index(after: start) < end else { return nil }
        let typed = String(request[request.index(after: start) ..< end])
        return (String(request[..<start]) + " " + String(request[request.index(after: end)...]), typed)
    }
}
