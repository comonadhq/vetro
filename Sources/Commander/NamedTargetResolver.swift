import AskEngine
import Foundation

public struct NamedTargetCandidate: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case finderItem
        case window
        case spotlightFile
    }

    public let id: String
    public let title: String
    public let subtitle: String
    public let path: String?
    public let kind: Kind

    public init(id: String, title: String, subtitle: String, path: String? = nil, kind: Kind) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.path = path
        self.kind = kind
    }
}

public enum NamedTargetResolution: Equatable, Sendable {
    case unique(NamedTargetCandidate)
    case ambiguous([NamedTargetCandidate])
    case incomplete([NamedTargetCandidate])
    case none
}

public enum NamedTargetResolver {
    private static let blockedSegments: Set<String> = [
        ".ssh", ".aws", ".gnupg", ".kube", ".netrc", ".env", "keychains", "1password", "passwords"
    ]

    public static func isProtectedPath(_ path: String) -> Bool {
        let components = path.split(separator: "/").map { $0.lowercased() }
        for segment in components {
            if segment == ".env" || segment.hasPrefix(".env.") || blockedSegments.contains(segment) {
                return true
            }
            if segment.hasPrefix("."), segment != ".", segment != ".." {
                return true
            }
        }
        return false
    }

    public static func resolve(
        query: String,
        candidates: [NamedTargetCandidate],
        isComplete: Bool = true,
        limit: Int = 6
    ) -> NamedTargetResolution {
        let needle = fold(query)
        guard !needle.isEmpty, limit > 0 else { return .none }
        let queryWords = needle.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)

        var scored: [(candidate: NamedTargetCandidate, score: Int)] = []
        for candidate in candidates {
            if let path = candidate.path, isProtectedPath(path) { continue }
            guard let score = score(candidate: candidate, needle: needle, queryWords: queryWords) else { continue }
            scored.append((candidate, score))
        }
        guard !scored.isEmpty else { return isComplete ? .none : .incomplete([]) }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.candidate.title != rhs.candidate.title {
                return lhs.candidate.title.localizedCaseInsensitiveCompare(rhs.candidate.title) == .orderedAscending
            }
            return lhs.candidate.id < rhs.candidate.id
        }
        guard let best = scored.first else { return isComplete ? .none : .incomplete([]) }
        let topTier = scored.filter { $0.score == best.score }
        if !isComplete {
            return .incomplete(Array(scored.prefix(limit).map(\.candidate)))
        }
        if topTier.count > 1 {
            return .ambiguous(Array(topTier.prefix(limit).map(\.candidate)))
        }
        if scored.count > 1, best.score < 100, scored[1].score >= best.score - 20 {
            return .ambiguous(Array(scored.prefix(limit).map(\.candidate)))
        }
        return .unique(best.candidate)
    }

    public static func disambiguate(
        _ phrase: String,
        among choices: [NamedTargetCandidate],
        isComplete: Bool = true
    ) -> NamedTargetResolution {
        guard !choices.isEmpty else { return isComplete ? .none : .incomplete([]) }
        let cleaned = fold(FollowUp.withoutOpening(phrase))
            .replacing(/^(?:the one |one |file |item )?(?:in |from |on )?(?:my |the )?/, with: "")
            .replacing(/[ ]+folder$/, with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \"“”.!?"))
        guard !cleaned.isEmpty else { return .none }
        let folderMatches = choices.filter { candidate in
            let sub = fold(candidate.subtitle)
            if sub == cleaned { return true }
            if let path = candidate.path {
                let segments = path.split(separator: "/").dropLast().map { fold(String($0)) }
                if segments.contains(cleaned) { return true }
            }
            return false
        }
        if !folderMatches.isEmpty {
            if !isComplete { return .incomplete(folderMatches) }
            return folderMatches.count == 1 ? .unique(folderMatches[0]) : .ambiguous(folderMatches)
        }
        return resolve(query: cleaned, candidates: choices, isComplete: isComplete, limit: max(choices.count, 6))
    }

    public static func matches(query: String, title: String) -> Bool {
        let needle = fold(query)
        guard !needle.isEmpty else { return false }
        let queryWords = needle.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let candidate = NamedTargetCandidate(id: title, title: title, subtitle: "", kind: .finderItem)
        return score(candidate: candidate, needle: needle, queryWords: queryWords) != nil
    }

    private static func score(candidate: NamedTargetCandidate, needle: String, queryWords: [String]) -> Int? {
        let title = fold(candidate.title)
        let stem = fold((candidate.title as NSString).deletingPathExtension)
        if title == needle || (!stem.isEmpty && stem == needle) { return 100 }
        if title.hasPrefix(needle) || (!stem.isEmpty && stem.hasPrefix(needle)) { return 80 }
        let titleWords = Set(title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        if !queryWords.isEmpty,
           queryWords.allSatisfy({ word in titleWords.contains { $0 == word || $0.hasPrefix(word) } }) {
            return 60
        }
        if title.contains(needle) { return 40 }
        return nil
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum GuideRequest {
    public static func parse(_ text: String) -> String? {
        let plain = FollowUp.withoutOpening(text)
        guard SpokenEntry(plain)?.isDefinite != true else { return nil }
        let prefix = /^(?:show me how to|guide me through|walk me through)[ ]+(.+)$/
        guard let match = plain.wholeMatch(of: prefix.ignoresCase()) else { return nil }
        let body = String(match.1).trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }
}
