import AskEngine
import Foundation

public struct PhraseCalibrationLine: Equatable, Sendable {
    public let prompt: String
    public let canonicalTarget: String

    public init(prompt: String, canonicalTarget: String) {
        self.prompt = prompt
        self.canonicalTarget = canonicalTarget
    }
}

public struct PhraseCalibrationAlias: Equatable, Sendable {
    public let heardKey: String
    public let canonicalName: String

    public init(heardKey: String, canonicalName: String) {
        self.heardKey = heardKey
        self.canonicalName = canonicalName
    }
}

public enum PhraseCalibrationResult: Equatable, Sendable {
    case recorded(completed: Int, remaining: Int)
    case completed([PhraseCalibrationAlias])
    case invalidInput
}

public struct PhraseCalibrationSession: Equatable, Sendable {
    public static let maxStoredAliases = 30
    public static let defaultLines: [PhraseCalibrationLine] = [
        PhraseCalibrationLine(prompt: "Open Calendar", canonicalTarget: "Calendar"),
        PhraseCalibrationLine(prompt: "Click Preview", canonicalTarget: "Preview"),
        PhraseCalibrationLine(prompt: "Open Notes", canonicalTarget: "Notes")
    ]

    public let lines: [PhraseCalibrationLine]
    private var completedCount = 0
    private var suggestions: [String: String] = [:]

    public var completedLines: Int { completedCount }
    public var currentLine: PhraseCalibrationLine? {
        lines.indices.contains(completedCount) ? lines[completedCount] : nil
    }

    public init(lines: [PhraseCalibrationLine] = PhraseCalibrationSession.defaultLines) {
        self.lines = lines.isEmpty ? Self.defaultLines : lines
    }

    public mutating func recordHeard(_ rawTranscript: String) -> PhraseCalibrationResult {
        guard let line = currentLine else { return .invalidInput }
        let cleaned = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return .invalidInput }
        if let extracted = Self.extractTarget(from: cleaned),
           Self.isSafeAlias(heard: extracted, canonical: line.canonicalTarget) {
            let key = extracted.lowercased()
            if key != line.canonicalTarget.lowercased() {
                suggestions[key] = line.canonicalTarget
            }
        }
        completedCount += 1
        if completedCount >= lines.count {
            let result = suggestions.sorted { $0.key < $1.key }.map {
                PhraseCalibrationAlias(heardKey: $0.key, canonicalName: $0.value)
            }
            suggestions.removeAll()
            return .completed(result)
        }
        return .recorded(completed: completedCount, remaining: lines.count - completedCount)
    }

    public static func merge(
        _ aliases: [PhraseCalibrationAlias],
        into existing: [String: String]
    ) -> [String: String] {
        var next = existing
        for alias in aliases {
            guard isSafeAlias(heard: alias.heardKey, canonical: alias.canonicalName) else { continue }
            let key = alias.heardKey.lowercased()
            if next[key] == nil, next.count >= maxStoredAliases { break }
            next[key] = alias.canonicalName
        }
        return next
    }

    public static func isValidName(_ value: String) -> Bool {
        guard value.count <= 60, value.first?.isWhitespace == false, value.last?.isWhitespace == false,
              value.contains(where: \.isLetter),
              value.allSatisfy({ $0.isLetter || $0.isNumber || " -+’'".contains($0) }) else { return false }
        let words = value.lowercased().split(separator: " ")
        return !words.contains { ["and", "then", "actually", "instead"].contains($0) }
    }

    public static func isSafeAlias(heard: String, canonical: String) -> Bool {
        guard isValidName(heard), isValidName(canonical), !AskFinder.staysWithPerson(heard),
              !AskFinder.staysWithPerson(canonical), SpokenEntry(heard)?.isDefinite != true else { return false }
        return true
    }

    private static func extractTarget(from transcript: String) -> String? {
        let plain = FollowUp.withoutOpening(transcript)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?\"“”"))
        guard !plain.isEmpty, SpokenEntry(plain)?.isDefinite != true else { return nil }
        let prefix = /^(?:open|launch|switch to|click|press|show me|highlight|choose|menu) +(.+)$/
        if let match = plain.wholeMatch(of: prefix.ignoresCase()) {
            return String(match.1).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return plain
    }
}
