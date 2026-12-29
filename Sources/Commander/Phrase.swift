import Foundation

struct Phrase: Equatable, Sendable {
    enum Part: Equatable, Sendable {
        case word(String)
        case slot(String)
    }

    let parts: [Part]
    var slots: [String] {
        parts.compactMap { if case let .slot(name) = $0 { name } else { nil } }
    }

    init?(_ pattern: String) {
        var parts: [Part] = []
        for token in pattern.split(whereSeparator: \.isWhitespace) {
            if token.first == "{", token.last == "}" {
                let name = String(token.dropFirst().dropLast())
                guard name.wholeMatch(of: /[a-z]{1,16}/) != nil else { return nil }
                if case .slot = parts.last { return nil }
                parts.append(.slot(name))
            } else {
                let word = String(token).folded()
                guard word.wholeMatch(of: /[\p{L}\p{N}'’-]+/) != nil else { return nil }
                parts.append(.word(word))
            }
        }
        guard case .word = parts.first, parts.count <= 16 else { return nil }
        self.parts = parts
        guard Set(slots).count == slots.count else { return nil }
    }

    func match(_ said: String) -> [String: String]? {
        let tokens = said.split(whereSeparator: \.isWhitespace)
        return match(tokens[...], parts[...], in: said)
    }

    private func match(
        _ tokens: ArraySlice<Substring>, _ parts: ArraySlice<Part>, in said: String
    ) -> [String: String]? {
        guard let part = parts.first else { return tokens.isEmpty ? [:] : nil }
        guard let token = tokens.first else { return nil }
        switch part {
        case let .word(word):
            guard Self.plain(token) == word else { return nil }
            return match(tokens.dropFirst(), parts.dropFirst(), in: said)
        case let .slot(name):
            for end in tokens.indices {
                guard var found = match(tokens[(end + 1)...], parts.dropFirst(), in: said) else { continue }
                let value = said[token.startIndex ..< tokens[end].endIndex]
                guard let clean = Self.value(value) else { return nil }
                found[name] = clean
                return found
            }
            return nil
        }
    }

    private static func plain(_ token: Substring) -> String {
        token.folded().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?:;\"“”"))
    }

    private static func value(_ text: Substring) -> String? {
        let quotes: [Character: Character] = ["\"": "\"", "“": "”"]
        var value = text
        if let first = value.first, let close = quotes[first], value.count > 2,
           value.dropFirst().firstIndex(of: close) == value.index(before: value.endIndex) {
            value = value.dropFirst().dropLast()
        }
        let clean = String(value).trimmingWhitespace()
        return clean.isEmpty || clean.contains(where: { "“”".contains($0) }) ? nil : clean
    }
}
