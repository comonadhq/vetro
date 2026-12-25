import Foundation

public enum MenuWireLimits {
    public static let maxSearchBytes = 128
    public static let maxTitleBytes = 256
    public static let maxShortcutKeyBytes = 8
    public static let pathDepth = 2 ... 6
    public static let maxMatches = 20

    static func validate(_ text: String, maxBytes: Int, name: String) throws(ProtocolError) {
        let isPlain = !text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
        guard !text.isEmpty, text.utf8.count <= maxBytes, isPlain else {
            throw .valueOutOfRange("\(name) out of range")
        }
    }
}

public struct MenuSearchText: Equatable, Sendable {
    public let value: String

    public init(_ value: String) throws(ProtocolError) {
        try MenuWireLimits.validate(value, maxBytes: MenuWireLimits.maxSearchBytes, name: "menu search text")
        self.value = value
    }
}

public struct MenuApp: Equatable, Sendable {
    public let bundleID: FrontmostAppBundleID
    public let name: String

    public init(bundleID: FrontmostAppBundleID, name: String) throws(ProtocolError) {
        try MenuWireLimits.validate(name, maxBytes: MenuWireLimits.maxTitleBytes, name: "menu app name")
        self.bundleID = bundleID
        self.name = name
    }
}

public struct MenuCommandName: Equatable, Hashable, Sendable {
    public static let pathSeparator = " ▸ "

    public let app: FrontmostAppBundleID
    public let path: [String]

    public var fullPath: String {
        path.joined(separator: Self.pathSeparator)
    }

    public init(app: FrontmostAppBundleID, path: [String]) throws(ProtocolError) {
        guard MenuWireLimits.pathDepth.contains(path.count) else {
            throw .valueOutOfRange("menu path depth out of range")
        }
        for title in path {
            try MenuWireLimits.validate(title, maxBytes: MenuWireLimits.maxTitleBytes, name: "menu title")
        }
        self.app = app
        self.path = path
    }
}

public struct MenuShortcut: Equatable, Sendable {
    public let modifiers: KeyModifiers
    public let key: String

    public init(modifiers: KeyModifiers, key: String) throws(ProtocolError) {
        try MenuWireLimits.validate(key, maxBytes: MenuWireLimits.maxShortcutKeyBytes, name: "menu shortcut key")
        guard modifiers.isSubset(of: [.shift, .control, .option, .command]) else {
            throw .valueOutOfRange("menu shortcut modifiers out of range")
        }
        self.modifiers = modifiers
        self.key = key
    }
}

public struct MenuCommandMatch: Equatable, Identifiable, Sendable {
    public let command: MenuCommandName
    public let isAvailable: Bool
    public let shortcut: MenuShortcut?

    public var id: MenuCommandName {
        command
    }

    public init(command: MenuCommandName, isAvailable: Bool, shortcut: MenuShortcut?) {
        self.command = command
        self.isAvailable = isAvailable
        self.shortcut = shortcut
    }
}

public struct MenuMatches: Equatable, Sendable {
    public let app: MenuApp
    public let rows: [MenuCommandMatch]
    public let hasMore: Bool

    public init(app: MenuApp, rows: [MenuCommandMatch], hasMore: Bool) throws(ProtocolError) {
        guard rows.count <= MenuWireLimits.maxMatches else {
            throw .valueOutOfRange("too many menu matches")
        }
        guard rows.allSatisfy({ $0.command.app == app.bundleID }) else {
            throw .valueOutOfRange("menu match of a different app")
        }
        guard Set(rows.map(\.command)).count == rows.count else {
            throw .valueOutOfRange("menu matches repeat a command")
        }
        self.app = app
        self.rows = rows
        self.hasMore = hasMore
    }
}

public enum MenuSearchOutcome: Equatable, Sendable {
    case found(MenuMatches)
    case inputBlocked(InputBlockReason)
    case noMenus
    case accessNeeded(MenuApp)
    case notResponding(MenuApp)
}

public enum MenuRunOutcome: Equatable, Sendable {
    case pressed
    case unconfirmed
    case inputBlocked(InputBlockReason)
    case notReady
    case appNotInFront
    case commandNotFound
    case commandOff
    case accessNeeded
    case notResponding
}
