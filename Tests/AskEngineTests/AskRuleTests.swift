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
        let lanes = 4
        await withTaskGroup(of: Void.self) { group in
            for lane in 0 ..< lanes {
                group.addTask {
                    for index in stride(from: lane, to: samples.count, by: lanes) {
                        await checkTheRules(on: samples[index])
                    }
                }
            }
        }
    }

    private func checkTheRules(on sample: AskSample) async {
        let finding = await AskFinder(model: nil).find(sample.request, in: sample.reading)
        #expect(sample.verdict(on: finding) != .wrong, "\(sample.request) | \(sample.expected ?? "-") | \(finding)")
        if case let .choose(controls, _) = finding {
            #expect(
                controls.contains { $0.name == sample.expected },
                "\(sample.request) | \(sample.expected ?? "-") | \(controls.map(\.name))"
            )
        }
    }
}
