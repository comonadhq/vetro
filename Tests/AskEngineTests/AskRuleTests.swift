import AskEngine
import Foundation
import Testing

@Suite("Rules on the sample requests")
struct AskRuleTests {
    @Test("Without a model, no sample request gives a wrong control", arguments: [
        "ask-samples", "ask-samples-unseen", "ask-samples-desktop", "ask-samples-spoken"
    ])
    func noWrongControl(_ name: String) async throws {
        let file = try #require(Bundle.module.url(forResource: name, withExtension: "txt"))
        let samples = try AskSamples.load(String(contentsOf: file, encoding: .utf8))
        try #require(!samples.isEmpty)
        var table: [AskVerdict: Int] = [:]
        for sample in samples {
            let finding = await AskFinder(model: nil).find(sample.request, in: sample.reading)
            let verdict = sample.verdict(on: finding)
            table[verdict, default: 0] += 1
            #expect(verdict != .wrong, "\(sample.request) | \(sample.expected ?? "-") | \(finding)")
            if case let .choose(controls, _) = finding {
                #expect(
                    controls.contains { $0.name == sample.expected },
                    "\(sample.request) | \(sample.expected ?? "-") | \(controls.map(\.name))"
                )
            }
        }
        print("RULES", name, AskVerdict.allCases.map { "\($0.rawValue) \(table[$0] ?? 0)" }.joined(separator: ", "))
    }
}
