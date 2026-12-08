import CoreProtocol

public struct SystemShortcut: Equatable, Sendable {
    public let scancode: UInt16
    public let modifiers: KeyModifiers

    public init(scancode: UInt16, modifiers: KeyModifiers) {
        self.scancode = scancode
        self.modifiers = modifiers
    }

    public var displayDescription: String {
        var parts: [String] = []
        if modifiers.contains(.control) {
            parts.append("Control")
        }
        if modifiers.contains(.option) {
            parts.append("Option")
        }
        if modifiers.contains(.shift) {
            parts.append("Shift")
        }
        if modifiers.contains(.command) {
            parts.append("Command")
        }
        parts.append(SystemShortcutTable.keyName(for: scancode))
        return parts.joined(separator: "-")
    }
}

public enum SystemShortcutTable {
    public static let gestureShortcutActions: [SystemAction] = [
        .missionControl,
        .appExpose,
        .spaceLeft,
        .spaceRight,
        .showDesktop
    ]

    public static func systemShortcut(for action: SystemAction) -> SystemShortcut? {
        switch action {
        case .spotlight:
            SystemShortcut(scancode: 49, modifiers: [.command])
        case .missionControl:
            SystemShortcut(scancode: 126, modifiers: [.control])
        case .spaceLeft:
            SystemShortcut(scancode: 123, modifiers: [.control])
        case .spaceRight:
            SystemShortcut(scancode: 124, modifiers: [.control])
        case .appSwitcher:
            SystemShortcut(scancode: 48, modifiers: [.command])
        case .appExpose:
            SystemShortcut(scancode: 125, modifiers: [.control])
        case .showDesktop:
            SystemShortcut(scancode: 103, modifiers: [])
        case .showApps,
             .brightnessDown,
             .brightnessUp,
             .mediaPrevious,
             .mediaPlayPause,
             .mediaNext,
             .volumeMute,
             .volumeDown,
             .volumeUp:
            nil
        }
    }

    private static let keyNames: [UInt16: String] = [
        48: "Tab",
        49: "Space",
        53: "Escape",
        96: "F5",
        97: "F6",
        98: "F7",
        99: "F3",
        100: "F8",
        101: "F9",
        103: "F11",
        109: "F10",
        111: "F12",
        118: "F4",
        120: "F2",
        122: "F1",
        123: "Left",
        124: "Right",
        125: "Down",
        126: "Up"
    ]

    public static func keyName(for scancode: UInt16) -> String {
        keyNames[scancode] ?? "Key 0x\(String(scancode, radix: 16, uppercase: true))"
    }
}
