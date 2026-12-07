import CoreProtocol

public struct SystemShortcut: Equatable, Sendable {
    public let scancode: UInt16
    public let modifiers: KeyModifiers

    public init(scancode: UInt16, modifiers: KeyModifiers) {
        self.scancode = scancode
        self.modifiers = modifiers
    }
}

public enum SystemShortcutTable {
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
}
