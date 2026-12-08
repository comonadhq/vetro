import CoreProtocol
import Foundation

struct ToolbarKeyDescriptor: Identifiable, Equatable, Sendable {
    let id: String
    let title: LocalizedStringResource
    let systemImage: String
    let tint: KitTint

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.systemImage == rhs.systemImage && lhs.tint == rhs.tint
    }
}

enum KeyboardToolbarCatalog {
    static let defaultSystemActionsRow: [String] = [
        "esc",
        "system-\(SystemAction.spotlight.rawValue)",
        "system-\(SystemAction.missionControl.rawValue)",
        "system-\(SystemAction.spaceLeft.rawValue)",
        "system-\(SystemAction.spaceRight.rawValue)",
        "system-\(SystemAction.appSwitcher.rawValue)"
    ]

    static let defaultMediaControlsRow: [String] = [
        "esc",
        "system-\(SystemAction.brightnessDown.rawValue)",
        "system-\(SystemAction.brightnessUp.rawValue)",
        "system-\(SystemAction.mediaPrevious.rawValue)",
        "system-\(SystemAction.mediaPlayPause.rawValue)",
        "system-\(SystemAction.mediaNext.rawValue)",
        "system-\(SystemAction.volumeMute.rawValue)",
        "system-\(SystemAction.volumeDown.rawValue)",
        "system-\(SystemAction.volumeUp.rawValue)"
    ]

    static let defaultFunctionKeysRow: [String] = ["esc"] + (1 ... 12).map { "f\($0)" }

    static let defaultModifierRow: [String] = [
        "tab",
        "modifier-\(KeyModifiers.control.rawValue)-left",
        "modifier-\(KeyModifiers.option.rawValue)-left",
        "modifier-\(KeyModifiers.command.rawValue)-left"
    ]

    static let extraModifierKeyIDs: [String] = [
        "modifier-\(KeyModifiers.shift.rawValue)-left",
        "modifier-\(KeyModifiers.shift.rawValue)-right",
        "modifier-\(KeyModifiers.option.rawValue)-right",
        "modifier-\(KeyModifiers.command.rawValue)-right"
    ]

    static let defaultHoldActions: [String: ToolbarHoldAction] = [
        "modifier-\(KeyModifiers.control.rawValue)-left": .modifier(.control),
        "modifier-\(KeyModifiers.option.rawValue)-left": .modifier(.option),
        "modifier-\(KeyModifiers.option.rawValue)-right": .modifier(.option),
        "modifier-\(KeyModifiers.command.rawValue)-left": .modifier(.command),
        "modifier-\(KeyModifiers.command.rawValue)-right": .modifier(.command),
        "modifier-\(KeyModifiers.shift.rawValue)-left": .modifier(.shift),
        "modifier-\(KeyModifiers.shift.rawValue)-right": .modifier(.shift)
    ]

    static let allCustomizableKeyIDs: Set<String> = Set(
        defaultSystemActionsRow
            + defaultMediaControlsRow
            + defaultFunctionKeysRow
            + defaultModifierRow
            + extraModifierKeyIDs
    )

    static func canonicalRowIDs(for row: ToolbarEditableRow) -> [String] {
        switch row {
        case .systemActions: defaultSystemActionsRow
        case .mediaControls: defaultMediaControlsRow
        case .functionKeys: defaultFunctionKeysRow
        case .modifierRow: defaultModifierRow
        }
    }

    static func descriptor(forKeyID keyID: String) -> ToolbarKeyDescriptor {
        if keyID == "esc" {
            return ToolbarKeyDescriptor(id: keyID, title: "Esc", systemImage: "escape", tint: .gray)
        }
        if keyID == "tab" {
            return ToolbarKeyDescriptor(id: keyID, title: "Tab", systemImage: "arrow.right.to.line", tint: .indigo)
        }
        if keyID.hasPrefix("f"), let number = Int(keyID.dropFirst()), (1 ... 12).contains(number) {
            return ToolbarKeyDescriptor(
                id: keyID,
                title: LocalizedStringResource(stringLiteral: "F\(number)"),
                systemImage: "keyboard",
                tint: .gray
            )
        }
        if keyID.hasPrefix("system-"),
           let raw = UInt8(keyID.dropFirst("system-".count)),
           let action = SystemAction(rawValue: raw) {
            return ToolbarKeyDescriptor(
                id: keyID,
                title: systemActionTitle(action),
                systemImage: systemActionImage(action),
                tint: systemActionTint(action)
            )
        }
        return modifierDescriptor(forKeyID: keyID) ?? ToolbarKeyDescriptor(
            id: keyID,
            title: LocalizedStringResource(stringLiteral: keyID),
            systemImage: "keyboard",
            tint: .gray
        )
    }

    private static func modifierDescriptor(forKeyID keyID: String) -> ToolbarKeyDescriptor? {
        switch keyID {
        case "modifier-\(KeyModifiers.control.rawValue)-left":
            ToolbarKeyDescriptor(id: keyID, title: "Control", systemImage: "control", tint: .blue)
        case "modifier-\(KeyModifiers.option.rawValue)-left":
            ToolbarKeyDescriptor(id: keyID, title: "Option", systemImage: "option", tint: .blue)
        case "modifier-\(KeyModifiers.option.rawValue)-right":
            ToolbarKeyDescriptor(id: keyID, title: "Right Option", systemImage: "option", tint: .blue)
        case "modifier-\(KeyModifiers.command.rawValue)-left":
            ToolbarKeyDescriptor(id: keyID, title: "Command", systemImage: "command", tint: .blue)
        case "modifier-\(KeyModifiers.command.rawValue)-right":
            ToolbarKeyDescriptor(id: keyID, title: "Right Command", systemImage: "command", tint: .blue)
        case "modifier-\(KeyModifiers.shift.rawValue)-left":
            ToolbarKeyDescriptor(id: keyID, title: "Left Shift", systemImage: "shift", tint: .blue)
        case "modifier-\(KeyModifiers.shift.rawValue)-right":
            ToolbarKeyDescriptor(id: keyID, title: "Right Shift", systemImage: "shift", tint: .blue)
        default:
            nil
        }
    }

    private static let systemActionTitles: [SystemAction: LocalizedStringResource] = [
        .spotlight: "Spotlight",
        .missionControl: "Mission Control",
        .spaceLeft: "Previous Space",
        .spaceRight: "Next Space",
        .appSwitcher: "App Switcher",
        .appExpose: "App Exposé",
        .showDesktop: "Show Desktop",
        .showApps: "Apps",
        .brightnessDown: "Brightness Down",
        .brightnessUp: "Brightness Up",
        .mediaPrevious: "Previous Track",
        .mediaPlayPause: "Play or Pause",
        .mediaNext: "Next Track",
        .volumeMute: "Mute",
        .volumeDown: "Volume Down",
        .volumeUp: "Volume Up"
    ]

    static func systemActionTitle(_ action: SystemAction) -> LocalizedStringResource {
        systemActionTitles[action] ?? "Action"
    }

    private static let systemActionImages: [SystemAction: String] = [
        .spotlight: "magnifyingglass",
        .missionControl: "rectangle.3.group",
        .spaceLeft: "arrow.left.square",
        .spaceRight: "arrow.right.square",
        .appSwitcher: "square.on.square",
        .appExpose: "rectangle.on.rectangle",
        .showDesktop: "macwindow.on.rectangle",
        .showApps: "square.grid.3x3",
        .brightnessDown: "sun.min",
        .brightnessUp: "sun.max",
        .mediaPrevious: "backward.fill",
        .mediaPlayPause: "playpause.fill",
        .mediaNext: "forward.fill",
        .volumeMute: "speaker.slash.fill",
        .volumeDown: "speaker.wave.1.fill",
        .volumeUp: "speaker.wave.3.fill"
    ]

    private static func systemActionImage(_ action: SystemAction) -> String {
        systemActionImages[action] ?? "command"
    }

    private static func systemActionTint(_ action: SystemAction) -> KitTint {
        switch action {
        case .brightnessDown, .brightnessUp: .orange
        case .mediaPrevious, .mediaPlayPause, .mediaNext: .teal
        case .volumeMute, .volumeDown, .volumeUp: .green
        case .spotlight, .missionControl, .spaceLeft, .spaceRight,
             .appSwitcher, .appExpose, .showDesktop, .showApps:
            .purple
        }
    }
}
