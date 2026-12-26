import Foundation

enum ScreenModel: String, CaseIterable, Sendable {
    case pointer
    case touch
}

enum ScreenView: String, CaseIterable, Sendable {
    case full
    case split
}

enum KeyboardKind: String, CaseIterable, Sendable {
    case mac
    case phone
}

enum ScreenSurface: CaseIterable, Sendable {
    case picture
    case trackpad
}

enum FingerRouting: Equatable, Sendable {
    case movesPointer
    case touchesPicture
}

enum ScreenTool: String, CaseIterable, Identifiable, Sendable {
    case pointer
    case touch
    case split
    case keyboard
    case commands
    case windows
    case mac

    var id: Self {
        self
    }

    var changesTheScreen: Bool {
        switch self {
        case .split, .keyboard: true
        case .pointer, .touch, .commands, .windows, .mac: false
        }
    }
}

struct ScreenSetup: Equatable, Sendable {
    var model: ScreenModel
    var view: ScreenView
    var isKeyboardShown: Bool
    var keyboard = KeyboardKind.mac
    var hasGamepad = false

    static func firstUse(isPad: Bool) -> Self {
        isPad
            ? Self(model: .touch, view: .full, isKeyboardShown: false)
            : Self(model: .pointer, view: .split, isKeyboardShown: true)
    }

    func routing(on surface: ScreenSurface) -> FingerRouting {
        switch (surface, model) {
        case (.picture, .touch): .touchesPicture
        case (.picture, .pointer), (.trackpad, .pointer), (.trackpad, .touch): .movesPointer
        }
    }

    func showsPointer(movedBy mover: PointerMover) -> Bool {
        model == .pointer || mover != .picture
    }

    func selecting(_ tool: ScreenTool) -> Self {
        var next = self
        next.hasGamepad = false
        switch tool {
        case .pointer: next.model = .pointer
        case .touch: next.model = .touch
        case .split: next.view = isActive(.split) ? .full : .split
        case .keyboard: next.isKeyboardShown = !isActive(.keyboard)
        case .commands, .windows, .mac: break
        }
        return next
    }

    func isActive(_ tool: ScreenTool) -> Bool {
        switch tool {
        case .pointer: model == .pointer
        case .touch: model == .touch
        case .split: view == .split && !hasGamepad
        case .keyboard: isKeyboardShown && !hasGamepad
        case .commands, .windows, .mac: false
        }
    }

    var forHardwareInput: Self {
        Self(model: model, view: .full, isKeyboardShown: false, keyboard: keyboard, hasGamepad: hasGamepad)
    }
}

enum ScreenSetupPreference {
    private static let keyPrefix = "uk.co.comonad.vetro.client.screenSetup."

    static func load(hostKey: String, from defaults: UserDefaults?) -> ScreenSetup? {
        let parts = defaults?.string(forKey: keyPrefix + hostKey)?.split(separator: ".").map(String.init) ?? []
        guard parts.count >= 3,
              let model = ScreenModel(rawValue: parts[0]),
              let view = ScreenView(rawValue: parts[1])
        else {
            return nil
        }
        return ScreenSetup(
            model: model,
            view: view,
            isKeyboardShown: parts[2] == "keyboard",
            keyboard: parts.dropFirst(3).first.flatMap(KeyboardKind.init(rawValue:)) ?? .mac
        )
    }

    static func save(_ setup: ScreenSetup, hostKey: String, to defaults: UserDefaults?) {
        let parts = [
            setup.model.rawValue,
            setup.view.rawValue,
            setup.isKeyboardShown ? "keyboard" : "none",
            setup.keyboard.rawValue
        ]
        defaults?.set(parts.joined(separator: "."), forKey: keyPrefix + hostKey)
    }

    static func remove(hostKey: String, from defaults: UserDefaults?) {
        defaults?.removeObject(forKey: keyPrefix + hostKey)
    }
}
