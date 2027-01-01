import Foundation

public enum ShortcutAction: String, CaseIterable, Equatable, Hashable, Sendable {
    case copy
    case paste
    case undo
    case find
    case newTab
    case closeTab
    case interrupt
    case clearScreen
    case build
    case run
    case stop
    case commandPalette
    case quickOpen
    case reload
    case addressBar
    case goToFolder
    case newFolder
    case getInfo
}

public struct ShortcutKeyStroke: Equatable, Hashable, Sendable {
    public let scancode: UInt16
    public let modifiers: KeyModifiers

    public init(scancode: UInt16, modifiers: KeyModifiers) {
        self.scancode = scancode
        self.modifiers = modifiers
    }

    public var inputEvents: [InputEvent] {
        let names = KeyName(drawnKey: scancode)
        return [
            .key(scancode: scancode, isDown: true, modifiers: modifiers, names: names),
            .key(scancode: scancode, isDown: false, modifiers: [], names: names)
        ]
    }
}

public struct ShortcutBinding: Equatable, Identifiable, Sendable {
    public let action: ShortcutAction
    public let title: String
    public let keyLegend: String
    public let keyStroke: ShortcutKeyStroke

    public var id: ShortcutAction {
        action
    }

    public init(
        action: ShortcutAction,
        title: String,
        keyLegend: String,
        keyStroke: ShortcutKeyStroke
    ) {
        self.action = action
        self.title = title
        self.keyLegend = keyLegend
        self.keyStroke = keyStroke
    }
}

public enum ShortcutPreset: String, CaseIterable, Equatable, Hashable, Sendable {
    case universal
    case terminal
    case xcode
    case browser
    case finder
    case codeEditor

    public static func forFrontmostApp(_ bundleID: FrontmostAppBundleID?) -> Self {
        guard let bundleID else {
            return .universal
        }
        return bundlePresets[bundleID.value] ?? .universal
    }

    public var displayName: String {
        switch self {
        case .universal: "Mac"
        case .terminal: "Terminal"
        case .xcode: "Xcode"
        case .browser: "Browser"
        case .finder: "Finder"
        case .codeEditor: "Editor"
        }
    }

    public var actions: [ShortcutAction] {
        switch self {
        case .universal:
            [.copy, .paste, .undo, .find]
        case .terminal:
            [.interrupt, .clearScreen, .newTab, .copy, .paste]
        case .xcode:
            [.build, .run, .stop, .quickOpen, .find]
        case .browser:
            [.addressBar, .newTab, .closeTab, .reload, .find]
        case .finder:
            [.goToFolder, .newFolder, .getInfo, .copy, .paste]
        case .codeEditor:
            [.commandPalette, .quickOpen, .find, .closeTab]
        }
    }

    public var bindings: [ShortcutBinding] {
        actions.map { binding(for: $0) }
    }

    public func keyStroke(for action: ShortcutAction) -> ShortcutKeyStroke {
        binding(for: action).keyStroke
    }

    public func binding(for action: ShortcutAction) -> ShortcutBinding {
        if self == .xcode, action == .quickOpen {
            return ShortcutBinding(
                action: action,
                title: "Open Quickly",
                keyLegend: "⇧⌘O",
                keyStroke: ShortcutKeyStroke(scancode: 0x1F, modifiers: [.command, .shift])
            )
        }
        let item = Self.spec(for: action)
        return ShortcutBinding(
            action: action,
            title: item.title,
            keyLegend: item.legend,
            keyStroke: item.stroke
        )
    }

    private struct ActionSpec {
        let title: String
        let legend: String
        let stroke: ShortcutKeyStroke
    }

    private static let actionSpecs: [ShortcutAction: ActionSpec] = [
        .copy: ActionSpec(
            title: "Copy",
            legend: "⌘C",
            stroke: ShortcutKeyStroke(scancode: 0x08, modifiers: [.command])
        ),
        .paste: ActionSpec(
            title: "Paste",
            legend: "⌘V",
            stroke: ShortcutKeyStroke(scancode: 0x09, modifiers: [.command])
        ),
        .undo: ActionSpec(
            title: "Undo",
            legend: "⌘Z",
            stroke: ShortcutKeyStroke(scancode: 0x06, modifiers: [.command])
        ),
        .find: ActionSpec(
            title: "Find",
            legend: "⌘F",
            stroke: ShortcutKeyStroke(scancode: 0x03, modifiers: [.command])
        ),
        .newTab: ActionSpec(
            title: "New Tab",
            legend: "⌘T",
            stroke: ShortcutKeyStroke(scancode: 0x11, modifiers: [.command])
        ),
        .closeTab: ActionSpec(
            title: "Close Tab",
            legend: "⌘W",
            stroke: ShortcutKeyStroke(scancode: 0x0D, modifiers: [.command])
        ),
        .interrupt: ActionSpec(
            title: "Interrupt",
            legend: "⌃C",
            stroke: ShortcutKeyStroke(scancode: 0x08, modifiers: [.control])
        ),
        .clearScreen: ActionSpec(
            title: "Clear",
            legend: "⌘K",
            stroke: ShortcutKeyStroke(scancode: 0x28, modifiers: [.command])
        ),
        .build: ActionSpec(
            title: "Build",
            legend: "⌘B",
            stroke: ShortcutKeyStroke(scancode: 0x0B, modifiers: [.command])
        ),
        .run: ActionSpec(
            title: "Run",
            legend: "⌘R",
            stroke: ShortcutKeyStroke(scancode: 0x0F, modifiers: [.command])
        ),
        .stop: ActionSpec(
            title: "Stop",
            legend: "⌘.",
            stroke: ShortcutKeyStroke(scancode: 0x2F, modifiers: [.command])
        ),
        .commandPalette: ActionSpec(
            title: "Commands",
            legend: "⇧⌘P",
            stroke: ShortcutKeyStroke(scancode: 0x23, modifiers: [.command, .shift])
        ),
        .quickOpen: ActionSpec(
            title: "Quick Open",
            legend: "⌘P",
            stroke: ShortcutKeyStroke(scancode: 0x23, modifiers: [.command])
        ),
        .reload: ActionSpec(
            title: "Reload",
            legend: "⌘R",
            stroke: ShortcutKeyStroke(scancode: 0x0F, modifiers: [.command])
        ),
        .addressBar: ActionSpec(
            title: "Address",
            legend: "⌘L",
            stroke: ShortcutKeyStroke(scancode: 0x25, modifiers: [.command])
        ),
        .goToFolder: ActionSpec(
            title: "Go to Folder",
            legend: "⇧⌘G",
            stroke: ShortcutKeyStroke(scancode: 0x05, modifiers: [.command, .shift])
        ),
        .newFolder: ActionSpec(
            title: "New Folder",
            legend: "⇧⌘N",
            stroke: ShortcutKeyStroke(scancode: 0x2D, modifiers: [.command, .shift])
        ),
        .getInfo: ActionSpec(
            title: "Get Info",
            legend: "⌘I",
            stroke: ShortcutKeyStroke(scancode: 0x22, modifiers: [.command])
        )
    ]

    private static func spec(for action: ShortcutAction) -> ActionSpec {
        guard let item = actionSpecs[action] else {
            preconditionFailure("Missing ShortcutPreset spec for \(action)")
        }
        return item
    }

    private static let bundlePresets: [String: Self] = [
        "com.apple.Terminal": .terminal,
        "com.googlecode.iterm2": .terminal,
        "com.apple.dt.Xcode": .xcode,
        "com.apple.Safari": .browser,
        "com.google.Chrome": .browser,
        "com.apple.finder": .finder,
        "com.microsoft.VSCode": .codeEditor,
        "com.todesktop.230313mzl4w4u92": .codeEditor
    ]
}
