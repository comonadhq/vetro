import Foundation

struct FunctionHit: Equatable, Identifiable, Sendable {
    let function: VetroFunction
    let mac: PairedHostRecord?
    let block: FunctionBlock?

    var id: String {
        [function.id, mac?.publicKeyHex].compactMap(\.self).joined(separator: ".")
    }
}

extension VetroFunction {
    static func hits(for query: String, macs: [PairedHostRecord], facts: FunctionFacts) -> [FunctionHit] {
        let hits = matches(for: query).flatMap { match in
            match.function.hits(macs: macs, facts: facts).map { (isNamed: match.rank == .name, hit: $0) }
        }
        let named = hits.filter(\.isNamed).map(\.hit)
        let others = hits.filter { !$0.isNamed }.map(\.hit)
        return named + others.filter { $0.block == nil } + others.filter { $0.block != nil }
    }

    static func hitsInCommands(for query: String, macs: [PairedHostRecord], facts: FunctionFacts) -> [FunctionHit] {
        let hits = hits(for: query, macs: macs, facts: facts).filter { ![.commands, .keepAsKey].contains($0.function) }
        let functions = hits.map(\.function).reduce(into: [VetroFunction]()) { functions, function in
            if functions.count < functionsInCommands, !functions.contains(function) {
                functions.append(function)
            }
        }
        return hits.filter { functions.contains($0.function) }
    }

    private static let functionsInCommands = 3

    private func hits(macs: [PairedHostRecord], facts: FunctionFacts) -> [FunctionHit] {
        if place.needsSession, !facts.isConnected {
            return [FunctionHit(function: self, mac: macs.first, block: block(facts, mac: macs.first))]
        }
        guard place == .macDetails || self == .connect else {
            return [FunctionHit(function: self, mac: nil, block: block(facts))]
        }
        return macs.filter(exists).map { FunctionHit(function: self, mac: $0, block: block(facts, mac: $0)) }
    }

    private func exists(for mac: PairedHostRecord) -> Bool {
        self != .cloudflareSignIn || mac.cloudflareNamedHostname != nil
    }
}

private extension VetroFunction {
    enum MatchRank: Int {
        case name
        case startOfName
        case partOfName
        case searchWord
    }

    static func matches(for query: String) -> [(function: Self, rank: MatchRank)] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else {
            return []
        }
        let phrase = words.joined(separator: " ")
        return all
            .compactMap { function in function.rank(phrase: phrase, words: words).map { (function, $0) } }
            .enumerated()
            .sorted { ($0.element.1.rawValue, $0.offset) < ($1.element.1.rawValue, $1.offset) }
            .map(\.element)
    }

    func rank(phrase: String, words: [Substring]) -> MatchRank? {
        let titles = Self.names(of: title)
        if titles.contains(where: { $0.compare(phrase, options: Self.loose) == .orderedSame }) {
            return .name
        }
        if titles.contains(where: { $0.range(of: phrase, options: Self.loose.union(.anchored)) != nil }) {
            return .startOfName
        }
        if titles.contains(where: { name in words.allSatisfy(name.localizedStandardContains) }) {
            return .partOfName
        }
        let names = titles + self.words.flatMap(Self.names)
        let isKnown = words.allSatisfy { word in names.contains { $0.localizedStandardContains(word) } }
        return isKnown ? .searchWord : nil
    }

    static let loose: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    static func names(of text: LocalizedStringResource) -> [String] {
        [String(localized: text), text.key]
    }
}
