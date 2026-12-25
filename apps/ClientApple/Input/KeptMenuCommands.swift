import CoreProtocol
import Foundation

enum KeptMenuCommands {
    private static let keyPrefix = "uk.co.comonad.vetro.client.keptMenuCommands."

    static func load(hostKey: String, from defaults: UserDefaults?) -> [MenuCommandName] {
        let saved = defaults?.array(forKey: keyPrefix + hostKey) ?? []
        return saved.compactMap { entry in
            guard let parts = entry as? [String],
                  let app = parts.first.flatMap({ try? FrontmostAppBundleID($0) })
            else {
                return nil
            }
            return try? MenuCommandName(app: app, path: Array(parts.dropFirst()))
        }
    }

    static func save(_ commands: [MenuCommandName], hostKey: String, to defaults: UserDefaults?) {
        defaults?.set(commands.map { [$0.app.value] + $0.path }, forKey: keyPrefix + hostKey)
    }

    static func remove(hostKey: String, from defaults: UserDefaults?) {
        defaults?.removeObject(forKey: keyPrefix + hostKey)
    }
}
