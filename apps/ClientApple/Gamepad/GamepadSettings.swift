import CoreGraphics
import CoreProtocol
import Foundation

struct GamepadSettings: Codable, Equatable, Sendable {
    static let turnSpeeds = 0.25 ... 3.0

    var moves: GamepadLayout.Moves = [:]
    var keys: [GamepadPart: GameKey] = [:]
    var turnSpeed = 1.0
    var steersByTilt = false
    var directGamepad: Bool?

    func key(for part: GamepadPart) -> GameKey? {
        keys[part] ?? GamepadKeys.standard[part]
    }

    static func load(app: FrontmostAppBundleID?, from defaults: UserDefaults?) -> Self {
        let data = defaults?.data(forKey: storageKey(for: app))
        return data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    func save(app: FrontmostAppBundleID?, to defaults: UserDefaults?) {
        defaults?.set(try? JSONEncoder().encode(self), forKey: Self.storageKey(for: app))
    }

    private static func storageKey(for app: FrontmostAppBundleID?) -> String {
        "uk.co.comonad.vetro.client.gamepad.\(app?.value ?? "any")"
    }
}
