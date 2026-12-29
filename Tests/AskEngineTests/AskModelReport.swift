import AskEngine
import AskModelApple
import Foundation
import Testing

@Suite(
    "Ask model report",
    .enabled(if: ProcessInfo.processInfo.environment["VETRO_LIVE_ASK"] != nil),
    .serialized
)
struct AskModelReport {
    @Test(
        "The built-in model answers the requests on the sample screens",
        arguments: [
            ("ask-samples", 200),
            ("ask-samples-unseen", 100),
            ("ask-samples-desktop", 100),
            ("ask-samples-spoken", 117)
        ]
    )
    func reportOfTheBuiltInModel(name: String, count: Int) async throws {
        let wanted = ProcessInfo.processInfo.environment["VETRO_LIVE_ASK"]
        guard wanted == "1" || wanted == name else { return }
        let file = try #require(Bundle.module.url(forResource: name, withExtension: "txt"))
        let samples = try AskSamples.load(String(contentsOf: file, encoding: .utf8))
        try #require(samples.count == count && !samples.isEmpty)
        try #require(samples.allSatisfy { sample in
            sample.expected == nil || sample.reading.controls.contains { $0.name == sample.expected }
        })
        print("Request set", name)
        let finder = AskFinder(model: BuiltInAskModel())
        var tables: [String: [AskVerdict: Int]] = [:]
        var times: [Duration] = []
        for sample in samples {
            let start = ContinuousClock.now
            let finding = await finder.find(sample.request, in: sample.reading)
            times.append(.now - start)
            let verdict = sample.verdict(on: finding)
            for key in ["all", sample.reading.app.name, sample.language] {
                tables[key, default: [:]][verdict, default: 0] += 1
            }
            if verdict != .right {
                print(verdict.rawValue, sample.language, sample.request, "|", sample.expected ?? "-", "|", finding)
            }
        }
        for (key, table) in tables.sorted(by: { $0.key < $1.key }) {
            print(key, AskVerdict.allCases.map { "\($0.rawValue) \(table[$0] ?? 0)" }.joined(separator: ", "))
        }
        let sorted = times.sorted()
        print("median \(sorted[sorted.count / 2]), slowest \(sorted[sorted.count - 1])")
    }
}
