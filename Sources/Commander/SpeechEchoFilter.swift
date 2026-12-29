import Foundation

public struct SpeechEchoFilter: Sendable {
    public enum Decision: Equatable, Sendable {
        case ignoreEcho
        case interruptStop
        case passThrough(String)
    }

    public struct RecentSpeech: Equatable, Sendable {
        public let text: String
        public let spokeAt: ContinuousClock.Instant
        public let isSpeaking: Bool

        public init(text: String, spokeAt: ContinuousClock.Instant, isSpeaking: Bool) {
            self.text = text
            self.spokeAt = spokeAt
            self.isSpeaking = isSpeaking
        }
    }

    public static let tailWindow = Duration.seconds(2)

    private static let stopPhrases: Set<String> = [
        "stop", "cancel", "be quiet", "quiet", "silence", "enough", "never mind",
        "stop talking", "stop speaking", "shut up", "hush",
        "arrete", "annuler", "tais toi",
        "stopp", "abbrechen", "ruhe", "leise",
        "detente", "para", "cancelar", "silencio",
        "fermati", "annulla", "silenzio", "basta",
        "parar", "pare",
        "停止", "止めて", "やめて", "黙って",
        "중지", "멈춰", "취소", "조용히",
        "停", "别说了", "取消", "安静", "安靜",
        "стоп", "хватит", "отмена", "тихо"
    ]

    public static func isDefaultStop(_ spoken: String) -> Bool {
        let stripped = normalized(spoken).replacing(/^(?:hey )?vetro[ ]/, with: "")
        return stopPhrases.contains(stripped)
    }

    public static func filterEcho(
        _ spoken: String,
        against recent: RecentSpeech?,
        now: ContinuousClock.Instant = .now,
        isStop: (String) -> Bool = Self.isDefaultStop
    ) -> Decision {
        let trimmed = spoken.trimmingWhitespace()
        guard !trimmed.isEmpty else { return .ignoreEcho }
        if isStop(trimmed) { return .interruptStop }
        guard let recent, recent.isSpeaking || recent.spokeAt.duration(to: now) <= tailWindow else {
            return .passThrough(trimmed)
        }
        let spokenNorm = normalized(trimmed)
        let recentNorm = normalized(recent.text)
        guard !spokenNorm.isEmpty, !recentNorm.isEmpty else { return .passThrough(trimmed) }
        if isEchoMatch(spoken: spokenNorm, recent: recentNorm, isSpeaking: recent.isSpeaking) {
            return .ignoreEcho
        }
        return .passThrough(trimmed)
    }

    private static func isEchoMatch(spoken: String, recent: String, isSpeaking: Bool) -> Bool {
        if spoken.count >= 4, recent.contains(spoken) { return true }
        let spokenCJK = cjkScalars(in: spoken)
        if !spokenCJK.isEmpty {
            let recentCJK = cjkScalars(in: recent)
            if isCJKEcho(spoken: spokenCJK, recent: recentCJK, isSpeaking: isSpeaking) { return true }
        }
        let spokenWords = spoken.split(separator: " ").map(String.init)
        let recentWords = recent.split(separator: " ").map(String.init)
        guard !spokenWords.isEmpty, !recentWords.isEmpty else { return false }
        return isWordEcho(spoken: spokenWords, recent: recentWords, isSpeaking: isSpeaking)
    }

    private static func isWordEcho(spoken: [String], recent: [String], isSpeaking: Bool) -> Bool {
        if spoken.count == 1 {
            guard isSpeaking else { return false }
            return recent.contains(spoken[0])
                || (spoken[0].count >= 2 && recent.contains { $0.hasPrefix(spoken[0]) })
        }
        if spoken.count == 2 {
            return appearsInOrder(spoken[0], spoken[1], in: recent, maxGap: 5, allowSecondPrefix: isSpeaking)
        }
        let recentSet = Set(recent)
        let matched = spoken.count(where: { recentSet.contains($0) })
        return Double(matched) / Double(spoken.count) >= 0.6
    }

    private static func appearsInOrder(
        _ first: String, _ second: String, in words: [String], maxGap: Int, allowSecondPrefix: Bool
    ) -> Bool {
        for index in words.indices where words[index] == first {
            let upper = min(words.count - 1, index + maxGap)
            guard index + 1 <= upper else { continue }
            let matched = words[(index + 1) ... upper].contains {
                $0 == second || (allowSecondPrefix && second.count >= 2 && $0.hasPrefix(second))
            }
            if matched { return true }
        }
        return false
    }

    private static func isCJKEcho(spoken: [Character], recent: [Character], isSpeaking: Bool) -> Bool {
        guard !recent.isEmpty else { return false }
        if spoken.count == 1 { return isSpeaking && recent.contains(spoken[0]) }
        let spokenStr = String(spoken)
        let recentStr = String(recent)
        if recentStr.contains(spokenStr) { return true }
        let spokenBigrams = bigrams(spoken)
        let recentBigrams = Set(bigrams(recent))
        guard !spokenBigrams.isEmpty else { return false }
        let matched = spokenBigrams.count(where: { recentBigrams.contains($0) })
        return Double(matched) / Double(spokenBigrams.count) >= 0.6
    }

    private static func bigrams(_ chars: [Character]) -> [String] {
        guard chars.count >= 2 else { return chars.map(String.init) }
        return (0 ..< (chars.count - 1)).map { String([chars[$0], chars[$0 + 1]]) }
    }

    private static func cjkScalars(in text: String) -> [Character] {
        text.filter { char in
            char.unicodeScalars.contains { scalar in
                switch scalar.value {
                case 0x3040 ... 0x30FF, 0x3400 ... 0x9FFF, 0xAC00 ... 0xD7AF, 0xF900 ... 0xFAFF: true
                default: false
                }
            }
        }
    }

    private static func normalized(_ text: String) -> String {
        let folded = text.folded()
        let cleaned = folded.map { char -> Character in
            char.isLetter || char.isNumber ? char : " "
        }
        return String(cleaned).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
