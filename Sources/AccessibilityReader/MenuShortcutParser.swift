import CoreProtocol

enum MenuShortcutParser {
    private static let glyphKeys: [Int: String] = [
        0x02: "⇥", 0x03: "⇥", 0x04: "⌤", 0x09: "Space", 0x0A: "⌦", 0x0B: "↩", 0x0C: "↩", 0x0D: "↩",
        0x17: "⌫", 0x1B: "⎋", 0x1C: "⌧", 0x62: "⇞", 0x64: "←", 0x65: "→", 0x66: "↖", 0x68: "↑",
        0x69: "↘", 0x6A: "↓", 0x6B: "⇟", 0x8C: "⏏",
        0x6F: "F1", 0x70: "F2", 0x71: "F3", 0x72: "F4", 0x73: "F5", 0x74: "F6", 0x75: "F7", 0x76: "F8",
        0x77: "F9", 0x78: "F10", 0x79: "F11", 0x7A: "F12"
    ]
    private static let characterKeys: [String: String] = [
        "\u{3}": "⌤", "\u{8}": "⌫", "\u{7F}": "⌫", "\t": "⇥", "\r": "↩", "\u{1B}": "⎋", " ": "Space",
        "\u{F700}": "↑", "\u{F701}": "↓", "\u{F702}": "←", "\u{F703}": "→", "\u{F728}": "⌦",
        "\u{F729}": "↖", "\u{F72B}": "↘", "\u{F72C}": "⇞", "\u{F72D}": "⇟"
    ]

    private static let knownModifierBits = 0b1111

    static func shortcut(from raw: RawMenuShortcut) -> MenuShortcut? {
        guard raw.modifiers & ~knownModifierBits == 0 else {
            return nil
        }
        let typed = raw.character.flatMap { characterKeys[$0] ?? $0.uppercased() }
        guard let key = raw.glyph.flatMap({ glyphKeys[$0] }) ?? typed else {
            return nil
        }
        return try? MenuShortcut(modifiers: modifiers(from: raw.modifiers), key: key)
    }

    private static func modifiers(from bits: Int) -> KeyModifiers {
        var modifiers: KeyModifiers = bits & 8 == 0 ? [.command] : []
        if bits & 1 != 0 { modifiers.insert(.shift) }
        if bits & 2 != 0 { modifiers.insert(.option) }
        if bits & 4 != 0 { modifiers.insert(.control) }
        return modifiers
    }
}
