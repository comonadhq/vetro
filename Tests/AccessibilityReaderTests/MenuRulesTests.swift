import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("Menu Rules Tests")
struct MenuRulesTests {
    @Test(
        "A shortcut keeps its keys, and the bits of macOS are not the bits of Vetro [control:menu-shortcut]",
        arguments: [
            ShortcutCase(raw: RawMenuShortcut(character: "s"), modifiers: [.command], key: "S"),
            ShortcutCase(raw: RawMenuShortcut(character: "S", modifiers: 1), modifiers: [.shift, .command], key: "S"),
            ShortcutCase(raw: RawMenuShortcut(character: "H", modifiers: 2), modifiers: [.option, .command], key: "H"),
            ShortcutCase(raw: RawMenuShortcut(character: "F", modifiers: 4), modifiers: [.control, .command], key: "F"),
            ShortcutCase(raw: RawMenuShortcut(glyph: 0x73, modifiers: 8), modifiers: [], key: "F5"),
            ShortcutCase(raw: RawMenuShortcut(character: "\u{8}"), modifiers: [.command], key: "⌫"),
            ShortcutCase(
                raw: RawMenuShortcut(character: " ", glyph: 0x09, modifiers: 12),
                modifiers: [.control],
                key: "Space"
            )
        ]
    )
    func shortcutKeepsItsKeys(shortcut: ShortcutCase) throws {
        #expect(try MenuShortcutParser.shortcut(from: shortcut.raw)
            == MenuShortcut(modifiers: shortcut.modifiers, key: shortcut.key))
    }

    @Test("A command with no key, or with the Globe key, has no shortcut")
    func commandWithNoKey() {
        #expect(MenuShortcutParser.shortcut(from: RawMenuShortcut()) == nil)
        #expect(MenuShortcutParser.shortcut(from: RawMenuShortcut(character: "")) == nil)
        #expect(MenuShortcutParser.shortcut(from: RawMenuShortcut(character: "F", modifiers: 24)) == nil)
    }

    @Test(
        "The start of a title comes first, then its words, then its menu [control:menu-word-match]",
        arguments: [
            WordCase(path: ["File", "Save As…"], text: "save", rank: 0),
            WordCase(path: ["File", "Save As…"], text: "as save", rank: 1),
            WordCase(path: ["Format", "Font", "Bold"], text: "font bold", rank: 2),
            WordCase(path: ["Ablage", "Größe ändern"], text: "grosse andern", rank: 0),
            WordCase(path: ["File", "Save"], text: "File ▸ Save", rank: 0),
            WordCase(path: ["File", "Save As…"], text: "File ▸ Save", rank: nil),
            WordCase(path: ["File", "Save"], text: "close", rank: nil),
            WordCase(path: ["File", "Save"], text: "  ", rank: nil)
        ]
    )
    func wordsRankTitles(word: WordCase) {
        #expect(MenuWordMatch.rank(of: word.path, for: word.text) == word.rank)
    }
}

struct ShortcutCase: Sendable {
    let raw: RawMenuShortcut
    let modifiers: KeyModifiers
    let key: String
}

struct WordCase: Sendable {
    let path: [String]
    let text: String
    let rank: Int?
}
