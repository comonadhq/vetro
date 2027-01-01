import Foundation

struct FunctionHit: Equatable, Identifiable, Sendable {
    let function: VetroFunction
    let mac: PairedHostRecord?
    let block: FunctionBlock?
    var macName: String?

    var shownMacName: String? {
        macName ?? mac?.hostName
    }

    var id: String {
        [function.id, mac?.publicKeyHex].compactMap(\.self).joined(separator: ".")
    }
}

struct FunctionResult: Equatable, Identifiable, Sendable {
    let function: VetroFunction
    let hits: [FunctionHit]

    var id: String {
        function.id
    }

    var block: FunctionBlock? {
        hits.contains { $0.block == nil } ? nil : hits.first?.block
    }

    var line: String {
        let line = function.line(blockedBy: block)
        guard function == .switchMac, hits.count == 1 || block != nil else {
            return line
        }
        return "\(hits.compactMap(\.shownMacName).formatted(.list(type: .and))) · \(line)"
    }
}

struct FunctionResults: Equatable, Sendable {
    let now: [FunctionResult]
    let inSession: [FunctionResult]
    let blocked: [FunctionResult]

    init(query: String, macs: [PairedHostRecord], facts: FunctionFacts) {
        let found = VetroFunction.matches(for: query).compactMap { match in
            FunctionResult(match.function, macs: macs, facts: facts).map { (isNamed: match.rank == .name, result: $0) }
        }
        let others = found.filter { !$0.isNamed }.map(\.result)
        let ordered = others.filter { !$0.function.removesSomething } + others.filter(\.function.removesSomething)
        let working = ordered.filter { $0.block == nil }
        let needsMac = { (result: FunctionResult) in result.function.place.needsSession && !facts.isConnected }
        now = found.filter(\.isNamed).map(\.result) + working.filter { !needsMac($0) }
        inSession = working.filter(needsMac)
        blocked = ordered.filter { $0.block != nil }
    }

    var all: [FunctionResult] {
        now + inSession + blocked
    }

    var inCommands: [FunctionResult] {
        Array(all.filter { ![.commands, .keepAsKey].contains($0.function) }.prefix(3))
    }
}

private extension FunctionResult {
    init?(_ function: VetroFunction, macs: [PairedHostRecord], facts: FunctionFacts) {
        let hits = function.hits(macs: macs, facts: facts)
        guard !hits.isEmpty else {
            return nil
        }
        self.init(function: function, hits: hits)
    }
}

extension VetroFunction {
    var removesSomething: Bool {
        [Self.removeMac, .removeApp, .freeUpSpace].contains(self)
    }
}

private extension VetroFunction {
    func hits(macs: [PairedHostRecord], facts: FunctionFacts) -> [FunctionHit] {
        guard self != .onlyThisDisplay || facts.isOnlyThisDisplayOffered,
              self != .blackScreens || facts.isBlackScreensOffered,
              self != .macAlerts || facts.hasAlerts,
              self != .wakeMac || facts.canWake,
              ![.deviceGroups, .deviceGroupOfMac].contains(self) || facts.hasGroups || macs.count > 1,
              self != .switchMac || (facts.isConnected && macs.count > 1)
        else {
            return []
        }
        let needsMac = place.needsSession && !facts.isConnected
        guard place == .macDetails || [.connect, .switchMac].contains(self) || Self.microphoneOfMac
            .contains(self) || needsMac,
            !(needsMac && macs.isEmpty)
        else {
            return [FunctionHit(function: self, mac: nil, block: block(facts))]
        }
        return macs.filter { exists(for: $0, facts: facts) }.map { mac in
            let name = mac.name(among: macs)
            return FunctionHit(
                function: self,
                mac: mac,
                block: block(facts, mac: mac),
                macName: name == mac.hostName ? nil : name
            )
        }
    }

    func exists(for mac: PairedHostRecord, facts: FunctionFacts) -> Bool {
        switch self {
        case .cloudflareSignIn: mac.cloudflareNamedHostname != nil
        case .switchMac: mac.publicKeyHex != facts.connectedMacKey
        default: true
        }
    }
}

extension VetroFunction {
    fileprivate enum MatchRank: Int {
        case name
        case startOfName
        case partOfName
        case searchWord
    }

    fileprivate static func matches(for query: String) -> [(function: Self, rank: MatchRank)] {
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

    private func rank(phrase: String, words: [Substring]) -> MatchRank? {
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

    private static let loose: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    private static func names(of text: LocalizedStringResource) -> [String] {
        [String(localized: text), text.key]
    }
}
