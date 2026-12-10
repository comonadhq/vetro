import Foundation
import Testing
@testable import NetworkAdapters

@Suite("ConnectionCheckEngine Localization Isolation")
struct ConnectionCheckEngineLocalizationTests {
    @Test("ConnectionCheckEngine emits typed reasons [control:client-connection-check-typed-reasons]")
    func connectionCheckEngineContainsZeroEnglishSentences() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let checkedFiles = [
            "Sources/NetworkAdapters/ConnectionCheckEngine.swift",
            "Sources/NetworkAdapters/ConnectionCheckStaggeredProbe.swift"
        ]
        let stringLiteralPattern = #""([^"\\]|\\.)*""#
        let regex = try NSRegularExpression(pattern: stringLiteralPattern)
        for relativePath in checkedFiles {
            let source = try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
            let range = NSRange(source.startIndex ..< source.endIndex, in: source)
            let literals = regex.matches(in: source, range: range).compactMap { match -> String? in
                guard let innerRange = Range(match.range, in: source) else {
                    return nil
                }
                return String(source[innerRange].dropFirst().dropLast())
            }
            let sentences = literals.filter { literal in
                literal.contains(" ") && literal.range(of: #"[A-Za-z]"#, options: .regularExpression) != nil
            }
            #expect(sentences.isEmpty, "Unexpected English sentences in \(relativePath): \(sentences)")
        }
    }
}
