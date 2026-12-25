import CoreProtocol
import Foundation

extension MenuShortcut {
    private static let modifierOrder: [KeyModifiers] = [.control, .option, .shift, .command]

    var legend: String {
        heldModifiers.map(Self.sign).joined() + key
    }

    var spokenName: String {
        (heldModifiers.map { String(localized: Self.name($0)) } + [spokenKey]).joined(separator: " ")
    }

    private var heldModifiers: [KeyModifiers] {
        Self.modifierOrder.filter(modifiers.contains)
    }

    private static func sign(_ modifier: KeyModifiers) -> String {
        switch modifier {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        default: "⌘"
        }
    }

    private static func name(_ modifier: KeyModifiers) -> LocalizedStringResource {
        switch modifier {
        case .control: "Control"
        case .option: "Option"
        case .shift: "Shift"
        default: "Command"
        }
    }

    private var spokenKey: String {
        let names: [String: LocalizedStringResource] = [
            "↩": "Return", "⌤": "Return", "⌫": "Delete", "⌦": "Forward Delete", "⇥": "Tab", "Space": "Space",
            "↑": "Up Arrow", "↓": "Down Arrow", "←": "Left Arrow", "→": "Right Arrow",
            "⇞": "Page Up", "⇟": "Page Down", "↖": "Home Key", "↘": "End Key", "⎋": "Escape", "⌧": "Clear", "⏏": "Eject"
        ]
        return names[key].map { String(localized: $0) } ?? key
    }
}

extension MenuCommandName {
    var title: String {
        path.last ?? ""
    }

    var menuPath: String {
        path.dropLast().joined(separator: Self.pathSeparator)
    }
}
