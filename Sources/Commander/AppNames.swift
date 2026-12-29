import Foundation

public struct AppNames: Equatable, Sendable {
    public static let none = Self([])

    public let names: [String]
    private let browser: String?

    public init(_ names: [String], browser: String? = nil) {
        var seen: Set<String> = []
        self.names = names.filter { !$0.isEmpty && seen.insert($0.folded()).inserted }
        self.browser = browser
    }

    public func match(_ said: String) -> String? {
        let edges = CharacterSet(charactersIn: " .,!?\"“”")
        let text = said.folded().trimmingCharacters(in: edges)
            .replacing(/^(?:the|my)[ ]/, with: "")
            .replacing(/[ ](?:app|application)$/, with: "")
        guard !text.isEmpty else { return nil }
        if ["browser", "web browser", "default browser"].contains(text) { return browser }
        if let exact = names.first(where: { $0.folded() == text }) { return exact }
        let wanted = Self.compact(text)
        guard !wanted.isEmpty else { return nil }
        let joined = names.filter { Self.compact($0.folded()) == wanted }
        if joined.count == 1 { return joined.first }
        guard wanted.count >= 6 else { return nil }
        let near = names.filter { Self.isOneSlipAway(Array(wanted), Array(Self.compact($0.folded()))) }
        return near.count == 1 ? near.first : nil
    }

    public func mentioned(in words: String) -> [String] {
        let text = Self.split(words.folded())
        let found = names.compactMap { name -> (range: Range<Int>, name: String)? in
            let wanted = Self.split(name.folded())
            guard !wanted.isEmpty, let start = Self.position(of: wanted, in: text) else { return nil }
            return (start ..< start + wanted.count, name)
        }
        let outer = found.filter { one in
            !found.contains { $0.range.count > one.range.count && $0.range.contains(one.range) }
        }
        return outer.sorted { $0.range.lowerBound < $1.range.lowerBound }.map(\.name)
    }

    static func split(_ text: String) -> [Substring] {
        text.split { !$0.isLetter && !$0.isNumber }
    }

    private static func compact(_ text: String) -> String {
        text.filter { $0.isLetter || $0.isNumber }
    }

    private static func position(of wanted: [Substring], in text: [Substring]) -> Int? {
        guard text.count >= wanted.count else { return nil }
        return (0 ... text.count - wanted.count).first { text[$0 ..< $0 + wanted.count].elementsEqual(wanted) }
    }

    private static func isOneSlipAway(_ one: [Character], _ other: [Character]) -> Bool {
        guard abs(one.count - other.count) <= 1, one != other else { return false }
        let start = zip(one, other).prefix { $0 == $1 }.count
        let rest = (one.dropFirst(start), other.dropFirst(start))
        if one.count == other.count {
            if rest.0.dropFirst().elementsEqual(rest.1.dropFirst()) { return true }
            return rest.0.count > 1 && rest.0.prefix(2).elementsEqual(rest.1.prefix(2).reversed())
                && rest.0.dropFirst(2).elementsEqual(rest.1.dropFirst(2))
        }
        return one.count > other.count
            ? rest.0.dropFirst().elementsEqual(rest.1)
            : rest.0.elementsEqual(rest.1.dropFirst())
    }
}
