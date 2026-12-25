import CoreGraphics
import Foundation

enum KeyFeedback: String, CaseIterable, Identifiable, Sendable {
    private static let storageKey = "uk.co.comonad.vetro.client.keyFeedback"

    case off
    case systemClick
    case mechanical

    var id: Self {
        self
    }

    var title: LocalizedStringResource {
        switch self {
        case .off: "Off"
        case .systemClick: "System Click"
        case .mechanical: "Mechanical"
        }
    }

    var tapStrength: CGFloat? {
        switch self {
        case .off: nil
        case .systemClick: 0.6
        case .mechanical: 1
        }
    }

    static func load(from defaults: UserDefaults?) -> Self {
        defaults?.string(forKey: storageKey).flatMap(Self.init) ?? .systemClick
    }

    func save(to defaults: UserDefaults?) {
        defaults?.set(rawValue, forKey: Self.storageKey)
    }
}

enum KeySound: CaseIterable, Equatable, Sendable {
    case letter
    case delete
    case wide

    static func heard(in effects: [KeyTouchEngine.Effect]) -> [Self] {
        let didRelease = effects.contains { if case .release = $0 { true } else { false } }
        return effects.compactMap { effect in
            switch effect {
            case .press(.modifier) where didRelease: nil
            case let .press(role), let .repeatPress(role): heard(for: role)
            case .hold(.none), .release, .mouseButton(isDown: false): nil
            case .hold, .mouseButton(isDown: true): .wide
            }
        }
    }

    static func heard(for role: MacKeyboardView.Role) -> Self? {
        switch role {
        case let .type(cap) where [MacKeycodeMap.deleteBackward, MacKeycodeMap.forwardDelete].contains(cap.scancode):
            .delete
        case let .type(cap) where wideScancodes.contains(cap.scancode): .wide
        case .type: .letter
        case .modifier, .system, .function: .wide
        case .dictation, .dictationLanguage: nil
        }
    }

    private static let wideScancodes: Set<UInt16> = [
        MacKeycodeMap.space, MacKeycodeMap.returnKey, MacKeycodeMap.tab, MacKeycodeMap.escape
    ]
}
