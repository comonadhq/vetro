import CoreProtocol
import Foundation

struct OwnShortcut: Hashable, Sendable {
    static let longestName = 40

    let name: String
    let keyStroke: ShortcutKeyStroke

    init(name: String, keyStroke: ShortcutKeyStroke) {
        self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.longestName))
        self.keyStroke = keyStroke
    }
}

enum ShortcutBarKey: Hashable, Sendable {
    case preset(ShortcutAction)
    case command(MenuCommandName)
    case own(OwnShortcut)
}

enum ShortcutScope: Hashable, Sendable {
    case app(FrontmostAppBundleID)
    case otherApps

    var preset: ShortcutPreset {
        switch self {
        case let .app(app): .forFrontmostApp(app)
        case .otherApps: .universal
        }
    }
}

struct ShortcutBarKeys: Equatable, Sendable {
    private var lists: [ShortcutScope: [ShortcutBarKey]] = [:]

    func scope(for app: FrontmostAppBundleID?) -> ShortcutScope {
        guard let app, lists[.app(app)] != nil || ShortcutPreset.forFrontmostApp(app) != .universal else {
            return .otherApps
        }
        return .app(app)
    }

    func keys(in scope: ShortcutScope) -> [ShortcutBarKey] {
        if let own = lists[scope] {
            return own
        }
        if case .app = scope, scope.preset == .universal {
            return keys(in: .otherApps)
        }
        return scope.preset.actions.map(ShortcutBarKey.preset)
    }

    func hasOwnKeys(in scope: ShortcutScope) -> Bool {
        lists[scope] != nil
    }

    mutating func add(_ key: ShortcutBarKey, to scope: ShortcutScope) {
        change(scope) { keys in
            [key] + keys.filter { $0 != key }
        }
    }

    mutating func replace(_ old: ShortcutBarKey, with new: ShortcutBarKey, in scope: ShortcutScope) {
        change(scope) { keys in
            keys.filter { $0 != new || $0 == old }.map { $0 == old ? new : $0 }
        }
    }

    mutating func remove(_ key: ShortcutBarKey, from scope: ShortcutScope) {
        change(scope) { keys in
            keys.filter { $0 != key }
        }
    }

    mutating func move(_ key: ShortcutBarKey, by places: Int, in scope: ShortcutScope) {
        change(scope) { keys in
            guard let place = keys.firstIndex(of: key) else {
                return keys
            }
            var moved = keys
            moved.remove(at: place)
            moved.insert(key, at: min(max(place + places, 0), moved.count))
            return moved
        }
    }

    mutating func reset(_ scope: ShortcutScope) {
        lists[scope] = nil
    }

    private mutating func change(_ scope: ShortcutScope, _ edit: ([ShortcutBarKey]) -> [ShortcutBarKey]) {
        let shown = keys(in: scope)
        let next = edit(shown)
        if next != shown {
            lists[scope] = next
        }
    }
}

extension ShortcutBarKeys {
    private static let keyPrefix = "uk.co.comonad.vetro.client.shortcutBarKeys."
    private static let oldKeyPrefix = "uk.co.comonad.vetro.client.keptMenuCommands."
    private static let otherAppsName = "*"

    static func load(hostKey: String, from defaults: UserDefaults?) -> Self {
        guard let saved = defaults?.dictionary(forKey: keyPrefix + hostKey) else {
            return takeOldCommands(hostKey: hostKey, from: defaults)
        }
        var result = Self()
        for (name, entries) in saved {
            guard let scope = scope(named: name), let entries = entries as? [Any] else {
                continue
            }
            result.lists[scope] = entries.compactMap { ($0 as? [String]).flatMap(ShortcutBarKey.init(entry:)) }
        }
        return result
    }

    func save(hostKey: String, to defaults: UserDefaults?) {
        let named = lists.map { scope, keys in (Self.name(of: scope), keys.map(\.entry)) }
        defaults?.set(Dictionary(uniqueKeysWithValues: named), forKey: Self.keyPrefix + hostKey)
    }

    static func remove(hostKey: String, from defaults: UserDefaults?) {
        defaults?.removeObject(forKey: keyPrefix + hostKey)
        defaults?.removeObject(forKey: oldKeyPrefix + hostKey)
    }

    private static func takeOldCommands(hostKey: String, from defaults: UserDefaults?) -> Self {
        var result = Self()
        guard let old = defaults?.array(forKey: oldKeyPrefix + hostKey) else {
            return result
        }
        for entry in old.reversed() {
            guard let parts = entry as? [String],
                  case let .command(command)? = ShortcutBarKey(entry: ["command"] + parts)
            else {
                continue
            }
            result.add(.command(command), to: .app(command.app))
        }
        result.save(hostKey: hostKey, to: defaults)
        defaults?.removeObject(forKey: oldKeyPrefix + hostKey)
        return result
    }

    private static func name(of scope: ShortcutScope) -> String {
        switch scope {
        case let .app(app): app.value
        case .otherApps: otherAppsName
        }
    }

    private static func scope(named name: String) -> ShortcutScope? {
        name == otherAppsName ? .otherApps : (try? FrontmostAppBundleID(name)).map(ShortcutScope.app)
    }
}

private extension ShortcutBarKey {
    var entry: [String] {
        switch self {
        case let .preset(action):
            ["preset", action.rawValue]
        case let .command(command):
            ["command", command.app.value] + command.path
        case let .own(own):
            ["own", own.name, String(own.keyStroke.scancode), String(own.keyStroke.modifiers.rawValue)]
        }
    }

    init?(entry: [String]) {
        let parts = Array(entry.dropFirst())
        switch entry.first {
        case "preset":
            guard parts.count == 1, let action = ShortcutAction(rawValue: parts[0]) else {
                return nil
            }
            self = .preset(action)
        case "command":
            guard let app = parts.first.flatMap({ try? FrontmostAppBundleID($0) }),
                  let command = try? MenuCommandName(app: app, path: Array(parts.dropFirst()))
            else {
                return nil
            }
            self = .command(command)
        case "own":
            guard parts.count == 3, let scancode = UInt16(parts[1]), let modifiers = UInt8(parts[2]) else {
                return nil
            }
            let stroke = ShortcutKeyStroke(scancode: scancode, modifiers: KeyModifiers(rawValue: modifiers))
            guard stroke.shown != nil else {
                return nil
            }
            self = .own(OwnShortcut(name: parts[0], keyStroke: stroke))
        default:
            return nil
        }
    }
}
