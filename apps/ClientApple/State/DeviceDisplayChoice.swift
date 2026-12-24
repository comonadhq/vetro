import Foundation

struct DeviceDisplayChoice: Equatable, Sendable {
    var isOn = false
    var textSize: MacTextSize

    static func firstUse(isPad: Bool) -> Self {
        Self(textSize: isPad ? .standard : .large)
    }
}

enum DeviceDisplayPreference {
    private static let keyPrefix = "uk.co.comonad.vetro.client.deviceDisplay."

    static func load(hostKey: String, from defaults: UserDefaults?) -> DeviceDisplayChoice? {
        let parts = defaults?.string(forKey: keyPrefix + hostKey)?.split(separator: ".").map(String.init) ?? []
        guard parts.count == 2, let textSize = MacTextSize(rawValue: parts[1]) else {
            return nil
        }
        return DeviceDisplayChoice(isOn: parts[0] == "on", textSize: textSize)
    }

    static func save(_ choice: DeviceDisplayChoice, hostKey: String, to defaults: UserDefaults?) {
        defaults?.set("\(choice.isOn ? "on" : "off").\(choice.textSize.rawValue)", forKey: keyPrefix + hostKey)
    }

    static func remove(hostKey: String, from defaults: UserDefaults?) {
        defaults?.removeObject(forKey: keyPrefix + hostKey)
    }
}
