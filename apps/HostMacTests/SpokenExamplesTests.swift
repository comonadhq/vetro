import AskEngine
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("The examples work in the language that Vetro hears")
struct SpokenExamplesTests {
    private static let names = [
        "de": ("Suchen", "WLAN"), "fr": ("Rechercher", "Wi-Fi"), "es": ("Buscar", "Wi-Fi"), "it": ("Cerca", "Wi-Fi"),
        "pt": ("Buscar", "Wi-Fi"), "ja": ("検索", "Wi-Fi"), "ko": ("검색", "Wi-Fi"), "zh": ("搜索", "Wi-Fi")
    ]

    @Test("English has no limit and starts with one step [control:voice-examples-english]")
    func english() throws {
        for identifier in ["en-GB", "en-US"] {
            let speech = SpokenExamples(Locale(identifier: identifier))
            #expect(speech.limit == nil)
            #expect(speech.examples.first == "Open Notes")
            for example in speech.examples { #expect(try DesktopPlan.make(example).steps.count == 1) }
        }
    }

    @Test("Another language gets the honest line [control:voice-examples-limit]", arguments: [
        ("de-DE", "German"), ("ja-JP", "Japanese"), ("ru-RU", "Russian")
    ])
    func limit(identifier: String, name: String) {
        #expect(
            SpokenExamples(Locale(identifier: identifier)).limit == "Vetro listens in \(name). Names of buttons, menus "
                + "and switches work. To open apps and move windows, speak English."
        )
    }

    @Test("With no example that works, Vetro gives none [control:voice-examples-none]", arguments: [
        ("zh-TW", 0), ("zh-HK", 0), ("zh-CN", 2), ("ru-RU", 0)
    ])
    func none(identifier: String, count: Int) {
        let speech = SpokenExamples(Locale(identifier: identifier))
        #expect(speech.examples.count == count && speech.limit != nil)
    }

    @Test(
        "Each example finds its control [control:voice-examples-work]",
        arguments: FullRun.isOn ? SpokenExamples.known.keys.sorted() : ["de", "ja"]
    )
    func work(code: String) async throws {
        let (button, toggle) = try #require(Self.names[code])
        let suite = DesktopAskTests()
        suite.windows.show([.window("Letter", [
            .button(button).placed(x: 100, y: 100), .box(toggle, 0).placed(x: 200, y: 100),
            .button("Preview").placed(x: 300, y: 100)
        ])])
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.language = code
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        let examples = SpokenExamples(Locale(identifier: code)).examples
        #expect(examples.count == 2)
        for (example, name) in zip(examples, [button, toggle]) {
            await desktop.take(utterance: example, on: mac)
            #expect(desktop.phase.highlightedControl?.name == name, "\(example): \(desktop.phase)")
            desktop.reset()
        }
    }
}
