import Foundation
import Testing
@testable import VetroClient

@Suite("Dictation Languages")
struct DictationLanguagesTests {
    @Test(
        "Two languages change places, a third one is refused, and the last one stays [control:dictation-language-pair]"
    )
    func pairOfLanguages() {
        let one = DictationLanguages(["en-US"])
        #expect(one.next == nil)
        #expect(one.switched == one)
        #expect(one.removing("en-US") == one)
        let two = one.adding("de-DE")
        #expect(two.names == ["de-DE", "en-US"])
        #expect(two.switched.names == ["en-US", "de-DE"])
        #expect(two.adding("fr-FR") == two)
        #expect(two.adding("en-US").active == "en-US")
        #expect(two.removing("de-DE") == one)
    }

    @Test(
        "The device keeps the pair, and a damaged value gives at most two languages [control:dictation-language-stored]"
    )
    func pairIsStored() throws {
        let suite = "vetro.test.dictation-languages.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(DictationLanguages.load(from: defaults) == DictationLanguages())
        DictationLanguages(["ja-JP", "en-GB"]).save(to: defaults)
        #expect(DictationLanguages.load(from: defaults).names == ["ja-JP", "en-GB"])
        let key = try #require(defaults.persistentDomain(forName: suite)?.keys.first)
        defaults.set(["", "de-DE", "de-DE", "??", "fr-FR", "it-IT"], forKey: key)
        #expect(DictationLanguages.load(from: defaults).names == ["de-DE", "fr-FR"])
        defaults.set(7, forKey: key)
        #expect(DictationLanguages.load(from: defaults) == DictationLanguages())
    }

    @Test(
        "The key shows the language, or the region when the languages are equal [control:dictation-chip-text]",
        arguments: [
            (["en-US", "de-DE"], "EN"), (["de-DE", "en-US"], "DE"), (["en-US", "en-GB"], "US"), (
                ["en-GB", "en-US"],
                "GB"
            ),
            (["zh-CN", "zh-TW"], "CN"), (["en-US"], nil), ([], nil)
        ] as [([String], String?)]
    )
    func chipText(names: [String], text: String?) {
        #expect(DictationLanguages(names).chipText == text)
    }

    struct Join: Sendable {
        let text: String
        var previous: Character? = "o"
        var language = "de-DE"
        let joined: String
    }

    @Test(
        "The first text after a change gets one space where the language uses spaces [control:dictation-switch-space]",
        arguments: [
            Join(text: "Hallo", joined: " Hallo"),
            Join(text: "Hallo", previous: " ", joined: "Hallo"),
            Join(text: "Hallo", previous: nil, joined: "Hallo"),
            Join(text: " Hallo", joined: " Hallo"),
            Join(text: ", und", joined: ", und"),
            Join(text: "", joined: ""),
            Join(text: "こんにちは", language: "ja-JP", joined: "こんにちは"),
            Join(text: "สวัสดี", language: "th-TH", joined: "สวัสดี")
        ]
    )
    func spaceAfterAChange(join: Join) {
        #expect(DictationLanguages.spaced(join.text, after: join.previous, in: join.language) == join.joined)
    }

    @Test("The language of the phone is the first choice, also in a different region [control:dictation-language-same]")
    func phoneLanguageIsTheFirstChoice() {
        let catalog = DictationCatalog(
            supported: ["de-DE", "en-US", "fr-FR", "ja-JP"], installed: ["en-US", "fr-FR"], phoneLanguage: "en-US"
        )
        #expect(catalog.chosen(from: DictationLanguages()).names == ["en-US"])
        #expect(catalog.suggested(for: DictationLanguages()) == ["en-US", "fr-FR"])
        #expect(Set(catalog.more(for: DictationLanguages())) == ["de-DE", "ja-JP"])
        #expect(catalog.suggested(for: DictationLanguages(["ja-JP"])).first == "ja-JP")
    }

    @Test(
        "The language key takes one column from Space and changes nothing else [control:dictation-chip-layout]",
        arguments: [
            MacKeyboardView.Arrangement.block, .halves, .joined
        ]
    )
    func languageKeyTakesOneColumn(arrangement: MacKeyboardView.Arrangement) {
        for layer in [MacKeyboardView.Layer.base, .function] {
            for isLeftHanded in [false, true] {
                let plain = MacKeyboardView.layout(arrangement, layer: layer, isLeftHanded: isLeftHanded)
                let both = MacKeyboardView.layout(
                    arrangement, layer: layer, isLeftHanded: isLeftHanded, languageCode: "DE"
                )
                for (plainRow, row) in zip(plain.flatMap(\.rows), both.flatMap(\.rows)) {
                    guard let place = row.firstIndex(where: { $0.role == .dictationLanguage("DE") }) else {
                        #expect(row == plainRow)
                        continue
                    }
                    #expect(row.filter { $0.id != "dictation-language" }.map(\.id) == plainRow.map(\.id))
                    let widths = [plainRow, row].map { keys in keys.reduce(CGFloat(0)) { $0 + $1.span } }
                    #expect(widths[0] == widths[1])
                    let neighbours = [place - 1, place + 1].compactMap { row.indices.contains($0) ? row[$0].id : nil }
                    #expect(neighbours.contains { $0.hasPrefix("space") })
                    #expect(arrangement == .halves && isLeftHanded || neighbours.contains("dictation"))
                }
                #expect(both.flatMap(\.rows).flatMap(\.self).count { $0.role == .dictationLanguage("DE") } == 1)
            }
        }
    }

    @Test("The language key has a name, makes no sound and is never selected [control:dictation-chip-spoken]")
    func languageKeyIsNamed() {
        let face = MacKeyboardKeyFace(role: .dictationLanguage("DE"))
        #expect(face.text == "DE")
        #expect(face.spokenName.key == "Dictation Language")
        #expect(KeySound.heard(for: .dictationLanguage("DE")) == nil)
        #expect(MacKeyboardView.accessibilityTraits(of: .dictationLanguage("DE"), isActive: true) == .isButton)
        #expect(MacKeyboardView.accessibilityTraits(of: .dictation, isActive: true) == [.isButton, .isSelected])
    }

    @Test("At the limit of iOS, only languages that are not chosen go [control:dictation-download-keeps-chosen]")
    func chosenLanguagesKeepTheirPlace() {
        let chosen = DictationLanguages(["en-US", "de-DE"])
        #expect(chosen.unused(in: ["en-US", "fr-FR", "ja-JP"], for: "ja-JP") == ["fr-FR"])
    }
}
