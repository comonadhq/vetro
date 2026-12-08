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

public struct ShortcutKeyStroke: Equatable, Sendable {
    public let scancode: UInt16
    public let modifiers: KeyModifiers

    public init(scancode: UInt16, modifiers: KeyModifiers) {
        self.scancode = scancode
        self.modifiers = modifiers
    }

    public var inputEvents: [InputEvent] {
        [
            .key(scancode: scancode, isDown: true, modifiers: modifiers),
            .key(scancode: scancode, isDown: false, modifiers: [])
        ]
    }
}

public struct ShortcutBinding: Equatable, Identifiable, Sendable {
    public let action: ShortcutAction
    public let title: String
    public let keyLegend: String
    public let systemImage: String
    public let keyStroke: ShortcutKeyStroke

    public var id: ShortcutAction {
        action
    }

    public init(
        action: ShortcutAction,
        title: String,
        keyLegend: String,
        systemImage: String,
        keyStroke: ShortcutKeyStroke
    ) {
        self.action = action
        self.title = title
        self.keyLegend = keyLegend
        self.systemImage = systemImage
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
            [.commandPalette, .quickOpen, .find, .newTab, .closeTab]
        }
    }

    public var bindings: [ShortcutBinding] {
        actions.map { binding(for: $0) }
    }

    public func keyStroke(for action: ShortcutAction) -> ShortcutKeyStroke {
        if self == .xcode, action == .quickOpen {
            return ShortcutKeyStroke(scancode: 0x1F, modifiers: [.command, .shift])
        }
        return Self.spec(for: action).stroke
    }

    public func binding(for action: ShortcutAction) -> ShortcutBinding {
        if self == .xcode, action == .quickOpen {
            return ShortcutBinding(
                action: action,
                title: "Open Quickly",
                keyLegend: "⇧⌘O",
                systemImage: "doc.text.magnifyingglass",
                keyStroke: ShortcutKeyStroke(scancode: 0x1F, modifiers: [.command, .shift])
            )
        }
        let item = Self.spec(for: action)
        return ShortcutBinding(
            action: action,
            title: item.title,
            keyLegend: item.legend,
            systemImage: item.symbol,
            keyStroke: item.stroke
        )
    }

    private struct ActionSpec {
        let title: String
        let legend: String
        let symbol: String
        let stroke: ShortcutKeyStroke
    }

    private static let actionSpecs: [ShortcutAction: ActionSpec] = [
        .copy: ActionSpec(
            title: "Copy",
            legend: "⌘C",
            symbol: "doc.on.doc",
            stroke: ShortcutKeyStroke(scancode: 0x08, modifiers: [.command])
        ),
        .paste: ActionSpec(
            title: "Paste",
            legend: "⌘V",
            symbol: "doc.on.clipboard",
            stroke: ShortcutKeyStroke(scancode: 0x09, modifiers: [.command])
        ),
        .undo: ActionSpec(
            title: "Undo",
            legend: "⌘Z",
            symbol: "arrow.uturn.backward",
            stroke: ShortcutKeyStroke(scancode: 0x06, modifiers: [.command])
        ),
        .find: ActionSpec(
            title: "Find",
            legend: "⌘F",
            symbol: "magnifyingglass",
            stroke: ShortcutKeyStroke(scancode: 0x03, modifiers: [.command])
        ),
        .newTab: ActionSpec(
            title: "New Tab",
            legend: "⌘T",
            symbol: "plus.square",
            stroke: ShortcutKeyStroke(scancode: 0x11, modifiers: [.command])
        ),
        .closeTab: ActionSpec(
            title: "Close Tab",
            legend: "⌘W",
            symbol: "xmark.square",
            stroke: ShortcutKeyStroke(scancode: 0x0D, modifiers: [.command])
        ),
        .interrupt: ActionSpec(
            title: "Interrupt",
            legend: "⌃C",
            symbol: "stop.circle",
            stroke: ShortcutKeyStroke(scancode: 0x08, modifiers: [.control])
        ),
        .clearScreen: ActionSpec(
            title: "Clear",
            legend: "⌘K",
            symbol: "eraser",
            stroke: ShortcutKeyStroke(scancode: 0x28, modifiers: [.command])
        ),
        .build: ActionSpec(
            title: "Build",
            legend: "⌘B",
            symbol: "hammer",
            stroke: ShortcutKeyStroke(scancode: 0x0B, modifiers: [.command])
        ),
        .run: ActionSpec(
            title: "Run",
            legend: "⌘R",
            symbol: "play.fill",
            stroke: ShortcutKeyStroke(scancode: 0x0F, modifiers: [.command])
        ),
        .stop: ActionSpec(
            title: "Stop",
            legend: "⌘.",
            symbol: "stop.fill",
            stroke: ShortcutKeyStroke(scancode: 0x2F, modifiers: [.command])
        ),
        .commandPalette: ActionSpec(
            title: "Commands",
            legend: "⇧⌘P",
            symbol: "command",
            stroke: ShortcutKeyStroke(scancode: 0x23, modifiers: [.command, .shift])
        ),
        .quickOpen: ActionSpec(
            title: "Quick Open",
            legend: "⌘P",
            symbol: "doc.text.magnifyingglass",
            stroke: ShortcutKeyStroke(scancode: 0x23, modifiers: [.command])
        ),
        .reload: ActionSpec(
            title: "Reload",
            legend: "⌘R",
            symbol: "arrow.clockwise",
            stroke: ShortcutKeyStroke(scancode: 0x0F, modifiers: [.command])
        ),
        .addressBar: ActionSpec(
            title: "Address",
            legend: "⌘L",
            symbol: "globe",
            stroke: ShortcutKeyStroke(scancode: 0x25, modifiers: [.command])
        ),
        .goToFolder: ActionSpec(
            title: "Go to Folder",
            legend: "⇧⌘G",
            symbol: "folder.badge.gearshape",
            stroke: ShortcutKeyStroke(scancode: 0x05, modifiers: [.command, .shift])
        ),
        .newFolder: ActionSpec(
            title: "New Folder",
            legend: "⇧⌘N",
            symbol: "folder.badge.plus",
            stroke: ShortcutKeyStroke(scancode: 0x2D, modifiers: [.command, .shift])
        ),
        .getInfo: ActionSpec(
            title: "Get Info",
            legend: "⌘I",
            symbol: "info.circle",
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
