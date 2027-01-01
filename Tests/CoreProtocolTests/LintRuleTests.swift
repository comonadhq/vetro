import Foundation
import Testing

@Suite("Lint Rule Tests")
struct LintRuleTests {
    @Test("The lint finds a read of an optional value in its own write, which ended the app", arguments: [
        ("ask.task?.wantedEnd = ask.task?.wantedEnd ?? end", true),
        ("self.ask.task?.wantedEnd = end\n    ?? ask.task?.wantedEnd", true),
        ("let wanted = ask.task?.wantedEnd ?? end\nask.task?.wantedEnd = wanted", false),
        ("job?.count = other.job?.count ?? jobs.count", false)
    ])
    func readInItsOwnWriteIsFound(line: String, isFound: Bool) throws {
        let config = try String(
            contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../.swiftlint.yml"),
            encoding: .utf8
        )
        let rule = try #require(config.components(separatedBy: "  read_in_own_optional_write:\n").last)
        let pattern = try #require(rule.components(separatedBy: "regex: '").dropFirst().first)
        let regex = try NSRegularExpression(
            pattern: String(pattern.prefix { $0 != "'" }),
            options: [.anchorsMatchLines, .dotMatchesLineSeparators]
        )
        #expect((regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil) == isFound)
    }
}
