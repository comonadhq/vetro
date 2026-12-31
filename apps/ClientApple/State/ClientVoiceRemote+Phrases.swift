import Foundation

extension ClientVoiceRemote {
    static func isHaltPhrase(_ phrase: String) -> Bool {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isDictationEntry(trimmed) else { return false }
        let folded = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty else { return false }
        let polite: Set = ["please", "could", "can", "would", "you", "bitte"]
        let remaining = words.drop { polite.contains($0) }
        guard let first = remaining.first else { return false }
        if remaining.prefix(2).joined(separator: " ") == "never mind" { return true }
        if leadingHalts.contains(first) { return true }
        let compact = words.joined()
        return unspacedHalts.contains { compact.contains($0) }
    }

    static func isOnlyHalt(_ phrase: String) -> Bool {
        guard isHaltPhrase(phrase) else { return false }
        let folded = phrase.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return unspacedHalts.contains(words.joined()) || words.joined(separator: " ") == "never mind"
            || words.allSatisfy { leadingHalts.contains($0) || aroundHalts.contains($0) }
    }

    private static let leadingHalts: Set = [
        "stop", "halt", "pause", "end", "cancel", "abort", "stopp", "stoppe",
        "beende", "pausiere", "halte", "deten", "detente", "para", "pausa", "termina",
        "arrete", "interromps", "ferma", "fermati", "interrompi", "basta", "pare", "encerre"
    ]
    private static let aroundHalts: Set = [
        "please",
        "could",
        "can",
        "would",
        "you",
        "bitte",
        "it",
        "that",
        "now",
        "listening"
    ]
    private static let unspacedHalts = ["停止", "止めて", "ストップ", "중지", "정지", "暂停", "暫停"]

    private static func isDictationEntry(_ trimmed: String) -> Bool {
        if hasQuotedDictation(trimmed) { return true }
        let said = trimmed.replacing(/^(?:(?:please|could you|can you|would you)[, ]+)+/.ignoresCase(), with: "")
        if said.wholeMatch(of: /dictate “([^”]+)”/.ignoresCase()) != nil { return true }
        let quoteOpens: Set<Character> = ["“", "„", "«", "「", "『", "\""]
        guard !said.contains(where: quoteOpens.contains) else { return false }
        if hasFieldFirstDictation(said) { return true }
        if let match = said.prefixMatch(of: /(\p{L}+)[ ]+/) {
            let verb = String(match.1).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            let always: Set = ["type", "dictate", "tippe", "escribe", "ecris", "scrivi", "escreva", "digite", "digita"]
            let withPlace: Set = [
                "write",
                "right",
                "enter",
                "insert",
                "put",
                "add",
                "schreibe",
                "gib",
                "introduce",
                "saisis",
                "inserisci"
            ]
            let body = String(said[match.range.upperBound...]).trimmingCharacters(in: .whitespaces)
            let connector = /[ ]+(?:in ?to|in|to|on|under|en|dans|nel|nella|em|na|im|ins|and (?:to|2|two))[ ]+/
            if !body.isEmpty,
               always.contains(verb) || (withPlace.contains(verb) && body.contains(connector.ignoresCase())) {
                return true
            }
        }
        return said.wholeMatch(of: /.+?に.+?(?:と|を)(?:入力|書いて|記入).*/) != nil
            || said.wholeMatch(of: /(?:请)?在.+?(?:中|里面|里)?(?:输入|填写|写入|輸入|填寫).+/) != nil
            || said.wholeMatch(of: /.+?에 .+?(?:이라고|라고|을|를)? ?(?:입력|써|적어).*/) != nil
    }

    private static func hasQuotedDictation(_ request: String) -> Bool {
        let pairs: [(Character, Character)] = [
            ("“", "”"), ("„", "“"), ("«", "»"), ("「", "」"), ("『", "』"), ("\"", "\"")
        ]
        guard let start = request.firstIndex(where: { letter in pairs.contains { $0.0 == letter } }),
              let close = pairs.first(where: { $0.0 == request[start] })?.1,
              let end = request.lastIndex(of: close), request.index(after: start) < end else { return false }
        let rest = String(request[..<start]) + " " + String(request[request.index(after: end)...])
        let folded = rest.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let spaced = " " + folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        let spacedTyping = [
            "type", "write", "enter", "fill", "schreibe", "schreib", "gib", "trage", "eingeben",
            "escribe", "introduce", "pon", "ecris", "saisis", "tape", "scrivi", "inserisci",
            "digita", "escreva", "digite"
        ]
        let unspacedTyping = ["入力", "입력", "输入", "填写"]
        return spacedTyping.contains { spaced.contains(" \($0) ") }
            || unspacedTyping.contains { folded.contains($0) }
            || folded.contains(/^\s*(?:(?:please|could you|can you|would you)[, ]+)?put +in(?:to)? +\S/)
    }

    private static func hasFieldFirstDictation(_ said: String) -> Bool {
        let into = /(?:in|into|under) (?:the )?.+?,? (?:type|write|enter|put|add) (.+)/
        let within = /(?:fill(?: in)?|feel) (?:(?:the|that) )?.+? with(in .+)/
        let fill = /(?:fill(?: in)?|feel|set) (?:(?:the|that) )?.+? (?:with|to) (.+)/
        let matched = said.wholeMatch(of: into.ignoresCase()).map { String($0.1) }
            ?? said.wholeMatch(of: within.ignoresCase()).map { String($0.1) }
            ?? said.wholeMatch(of: fill.ignoresCase()).map { String($0.1) }
        guard let body = matched else { return false }
        let folded = body.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded.wholeMatch(of: /(?:(?:some|my|the|a) )?(?:text|words|something|draft|message)/) == nil
    }
}
