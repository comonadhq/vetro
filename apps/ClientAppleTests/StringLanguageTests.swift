import Foundation
import NaturalLanguage
import Testing
@testable import VetroClient

@Suite("Each text stands under its own language")
struct StringLanguageTests {
    private static let languages: [String: NLLanguage] = [
        "de": .german, "fr": .french, "es": .spanish, "it": .italian, "pt-BR": .portuguese,
        "ja": .japanese, "ko": .korean, "zh-Hans": .simplifiedChinese
    ]

    @Test(
        "No two languages of a text are exchanged [control:client-texts-own-language]",
        .enabled(if: FullRun.isOn),
        arguments: [
            "apps/ClientApple/Localizable.xcstrings",
            "apps/ClientApple/Widgets/Localizable.xcstrings",
            "apps/ClientApple/Microphone/WordLine.xcstrings"
        ]
    )
    func textsAreNotExchanged(path: String) throws {
        let catalog = try StringCatalogFile.load(from: Self.repositoryRoot.appending(path: path))
        for (key, entry) in catalog.strings {
            var looksLike: [String: NLLanguage] = [:]
            for code in Self.languages.keys {
                if let text = entry.localizations?[code]?.stringUnit?.value {
                    looksLike[code] = Self.language(of: text)
                }
            }
            for (code, found) in looksLike where found != Self.languages[code] {
                let other = Self.languages.first { $0.value == found }?.key
                let isExchanged = other.flatMap { looksLike[$0] } == Self.languages[code]
                #expect(!isExchanged, "\(key): \(code) and \(other ?? "") are exchanged")
            }
        }
    }

    @Test("The detector finds a pair that is exchanged", .enabled(if: FullRun.isOn))
    func detectorFindsAnExchange() {
        #expect(Self.language(of: "%@ est toujours verrouillé.") == .french)
        #expect(Self.language(of: "%@ sigue bloqueado.") == .spanish)
    }

    @Test("The group of the controls has its own word, not the name of a key [control:mac-tile-group-name]")
    func controlsGroupHasItsOwnWord() throws {
        let catalog = try StringCatalogFile.load(
            from: Self.repositoryRoot.appending(path: "apps/ClientApple/Localizable.xcstrings")
        )
        let entry = try #require(catalog.strings[MacTile.Group.controls.title.key]?.localizations)
        let words = ["en-GB": "Control", "de": "Steuerung", "pt-BR": "Controle", "ja": "操作", "zh-Hans": "控制"]
        for (code, word) in words {
            #expect(entry[code]?.stringUnit?.value == word, "\(code)")
        }
    }

    private static let repositoryRoot = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func language(of text: String) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = Array(languages.values) + [.english]
        recognizer.processString(text.replacing("%@", with: ""))
        return recognizer.languageHypotheses(withMaximum: 1).first { $0.value > 0.9 }?.key
    }
}
