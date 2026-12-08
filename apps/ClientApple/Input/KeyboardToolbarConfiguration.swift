import CoreProtocol
import Foundation

enum ToolbarEditableRow: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case systemActions
    case mediaControls
    case functionKeys
    case modifierRow

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .systemActions: "System"
        case .mediaControls: "Media"
        case .functionKeys: "F1–F12"
        case .modifierRow: "Modifiers"
        }
    }

    var sectionTitle: LocalizedStringResource {
        switch self {
        case .systemActions: "Function Row — System Actions"
        case .mediaControls: "Function Row — Media Controls"
        case .functionKeys: "Function Row — F1 to F12"
        case .modifierRow: "Modifier Row"
        }
    }
}

enum ToolbarModifierKey: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case control
    case option
    case shift
    case command

    var id: String {
        rawValue
    }

    var keyModifier: KeyModifiers {
        switch self {
        case .control: .control
        case .option: .option
        case .shift: .shift
        case .command: .command
        }
    }

    var scancode: UInt16 {
        switch self {
        case .control: MacKeycodeMap.control
        case .option: MacKeycodeMap.option
        case .shift: MacKeycodeMap.shift
        case .command: MacKeycodeMap.command
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .control: "Control"
        case .option: "Option"
        case .shift: "Shift"
        case .command: "Command"
        }
    }

    var systemImage: String {
        rawValue
    }
}

enum ToolbarShortcutPreset: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case copy
    case paste
    case cut
    case undo
    case redo
    case selectAll
    case save
    case find
    case newTab
    case closeWindow
    case quitApp
    case forceQuit

    var id: String {
        rawValue
    }

    var scancode: UInt16 {
        switch self {
        case .copy: MacKeycodeMap.keyC
        case .paste: MacKeycodeMap.keyV
        case .cut: MacKeycodeMap.keyX
        case .undo, .redo: MacKeycodeMap.keyZ
        case .selectAll: MacKeycodeMap.keyA
        case .save: MacKeycodeMap.keyS
        case .find: MacKeycodeMap.keyF
        case .newTab: MacKeycodeMap.keyT
        case .closeWindow: MacKeycodeMap.keyW
        case .quitApp: MacKeycodeMap.keyQ
        case .forceQuit: MacKeycodeMap.escape
        }
    }

    var modifiers: KeyModifiers {
        switch self {
        case .copy, .paste, .cut, .undo, .selectAll, .save, .find, .newTab, .closeWindow, .quitApp:
            [.command]
        case .redo:
            [.shift, .command]
        case .forceQuit:
            [.option, .command]
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .copy: "Copy (⌘C)"
        case .paste: "Paste (⌘V)"
        case .cut: "Cut (⌘X)"
        case .undo: "Undo (⌘Z)"
        case .redo: "Redo (⇧⌘Z)"
        case .selectAll: "Select All (⌘A)"
        case .save: "Save (⌘S)"
        case .find: "Find (⌘F)"
        case .newTab: "New Tab (⌘T)"
        case .closeWindow: "Close Window (⌘W)"
        case .quitApp: "Quit App (⌘Q)"
        case .forceQuit: "Force Quit (⌥⌘⎋)"
        }
    }
}

enum ToolbarHoldAction: Equatable, Hashable, Sendable {
    case none
    case modifier(ToolbarModifierKey)
    case systemAction(SystemAction)
    case shortcut(ToolbarShortcutPreset)

    var displayTitle: LocalizedStringResource {
        switch self {
        case .none:
            "None"
        case let .modifier(modifier):
            modifier.title
        case let .systemAction(action):
            KeyboardToolbarCatalog.systemActionTitle(action)
        case let .shortcut(preset):
            preset.title
        }
    }

    var spokenHoldPhrase: String? {
        switch self {
        case .none:
            nil
        case let .modifier(modifier):
            "Hold to keep \(String(localized: modifier.title)) pressed"
        case let .systemAction(action):
            "Hold for \(String(localized: KeyboardToolbarCatalog.systemActionTitle(action)))"
        case let .shortcut(preset):
            "Hold for \(String(localized: preset.title))"
        }
    }

    var accessibilityActionTitle: String {
        switch self {
        case .none:
            ""
        case let .modifier(modifier):
            "Toggle \(String(localized: modifier.title))"
        case let .systemAction(action):
            String(localized: KeyboardToolbarCatalog.systemActionTitle(action))
        case let .shortcut(preset):
            String(localized: preset.title)
        }
    }
}

extension ToolbarHoldAction: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind
        case modifier
        case systemActionRawValue
        case shortcut
    }

    private enum Kind: String, Codable {
        case none
        case modifier
        case systemAction
        case shortcut
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        switch kind {
        case .none:
            self = .none
        case .modifier:
            let modifier = try container.decode(ToolbarModifierKey.self, forKey: .modifier)
            self = .modifier(modifier)
        case .systemAction:
            let rawValue = try container.decode(UInt8.self, forKey: .systemActionRawValue)
            guard let action = SystemAction(rawValue: rawValue) else {
                self = .none
                return
            }
            self = .systemAction(action)
        case .shortcut:
            let shortcut = try container.decode(ToolbarShortcutPreset.self, forKey: .shortcut)
            self = .shortcut(shortcut)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none:
            try container.encode(Kind.none, forKey: .kind)
        case let .modifier(modifier):
            try container.encode(Kind.modifier, forKey: .kind)
            try container.encode(modifier, forKey: .modifier)
        case let .systemAction(action):
            try container.encode(Kind.systemAction, forKey: .kind)
            try container.encode(action.rawValue, forKey: .systemActionRawValue)
        case let .shortcut(preset):
            try container.encode(Kind.shortcut, forKey: .kind)
            try container.encode(preset, forKey: .shortcut)
        }
    }
}

struct KeyboardToolbarConfiguration: Codable, Equatable, Sendable {
    var systemActionsRow: [String]
    var mediaControlsRow: [String]
    var functionKeysRow: [String]
    var modifierRow: [String]
    var holdActions: [String: ToolbarHoldAction]

    static let `default` = Self(
        systemActionsRow: KeyboardToolbarCatalog.defaultSystemActionsRow,
        mediaControlsRow: KeyboardToolbarCatalog.defaultMediaControlsRow,
        functionKeysRow: KeyboardToolbarCatalog.defaultFunctionKeysRow,
        modifierRow: KeyboardToolbarCatalog.defaultModifierRow,
        holdActions: KeyboardToolbarCatalog.defaultHoldActions
    )

    func keyIDs(for row: ToolbarEditableRow) -> [String] {
        switch row {
        case .systemActions: systemActionsRow
        case .mediaControls: mediaControlsRow
        case .functionKeys: functionKeysRow
        case .modifierRow: modifierRow
        }
    }

    func keyIDs(for functionRow: MacKeyboardView.FunctionRow) -> [String] {
        switch functionRow {
        case .systemActions: systemActionsRow
        case .mediaControls: mediaControlsRow
        case .functionKeys: functionKeysRow
        }
    }

    func holdAction(forKeyID keyID: String) -> ToolbarHoldAction {
        holdActions[keyID] ?? .none
    }

    func normalized() -> Self {
        let validIDs = KeyboardToolbarCatalog.allCustomizableKeyIDs
        var cleanedHoldActions: [String: ToolbarHoldAction] = [:]
        for (keyID, action) in holdActions where validIDs.contains(keyID) && action != .none {
            cleanedHoldActions[keyID] = action
        }
        return Self(
            systemActionsRow: Self.normalizeRow(
                systemActionsRow,
                canonical: KeyboardToolbarCatalog.defaultSystemActionsRow
            ),
            mediaControlsRow: Self.normalizeRow(
                mediaControlsRow,
                canonical: KeyboardToolbarCatalog.defaultMediaControlsRow
            ),
            functionKeysRow: Self.normalizeRow(
                functionKeysRow,
                canonical: KeyboardToolbarCatalog.defaultFunctionKeysRow
            ),
            modifierRow: Self.normalizeRow(
                modifierRow,
                canonical: KeyboardToolbarCatalog.defaultModifierRow
            ),
            holdActions: cleanedHoldActions
        )
    }

    func movingKey(in row: ToolbarEditableRow, from sourceIndex: Int, to destinationIndex: Int) -> Self {
        var copy = normalized()
        var items = copy.keyIDs(for: row)
        guard items.indices.contains(sourceIndex),
              items.indices.contains(destinationIndex),
              sourceIndex != destinationIndex
        else {
            return copy
        }
        let moved = items.remove(at: sourceIndex)
        items.insert(moved, at: destinationIndex)
        switch row {
        case .systemActions:
            copy.systemActionsRow = items
        case .mediaControls:
            copy.mediaControlsRow = items
        case .functionKeys:
            copy.functionKeysRow = items
        case .modifierRow:
            copy.modifierRow = items
        }
        return copy
    }

    func settingHoldAction(_ action: ToolbarHoldAction, forKeyID keyID: String) -> Self {
        var copy = normalized()
        guard KeyboardToolbarCatalog.allCustomizableKeyIDs.contains(keyID) else {
            return copy
        }
        if action == .none {
            copy.holdActions.removeValue(forKey: keyID)
        } else {
            copy.holdActions[keyID] = action
        }
        return copy
    }

    private static func normalizeRow(_ raw: [String], canonical: [String]) -> [String] {
        let allowed = Set(canonical)
        var seen: Set<String> = []
        var ordered: [String] = []
        ordered.reserveCapacity(canonical.count)
        for id in raw where allowed.contains(id) && seen.insert(id).inserted {
            ordered.append(id)
        }
        for id in canonical where seen.insert(id).inserted {
            ordered.append(id)
        }
        return ordered
    }
}

enum KeyboardToolbarPreference {
    static let storageKey = "uk.co.comonad.vetro.client.keyboardToolbarConfiguration"

    static func load(from defaults: UserDefaults?) -> KeyboardToolbarConfiguration {
        guard let data = defaults?.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(KeyboardToolbarConfiguration.self, from: data)
        else {
            return .default
        }
        return decoded.normalized()
    }

    static func save(_ configuration: KeyboardToolbarConfiguration, to defaults: UserDefaults?) {
        let normalized = configuration.normalized()
        guard let data = try? JSONEncoder().encode(normalized) else {
            return
        }
        defaults?.set(data, forKey: storageKey)
    }
}
