import Foundation

enum StartFinger: String, CaseIterable, Codable, Identifiable, Sendable {
    case lastUsed
    case pointer
    case touch

    var id: Self {
        self
    }

    var title: LocalizedStringResource {
        switch self {
        case .lastUsed: "Last Used"
        case .pointer: VetroFunction.pointer.title
        case .touch: VetroFunction.touch.title
        }
    }

    fileprivate var model: ScreenModel? {
        switch self {
        case .lastUsed: nil
        case .pointer: .pointer
        case .touch: .touch
        }
    }
}

enum StartView: String, CaseIterable, Codable, Identifiable, Sendable {
    case lastUsed
    case split
    case full

    var id: Self {
        self
    }

    var title: LocalizedStringResource {
        switch self {
        case .lastUsed: "Last Used"
        case .split: VetroFunction.splitView.title
        case .full: "Full Picture"
        }
    }

    fileprivate var view: ScreenView? {
        switch self {
        case .lastUsed: nil
        case .split: .split
        case .full: .full
        }
    }
}

enum StartOpen: Hashable, Codable, Sendable {
    case lastUsed
    case list
    case mac(publicKeyHex: String)
}

struct StartSetup: Equatable, Codable, Sendable {
    var finger = StartFinger.lastUsed
    var view = StartView.lastUsed

    func screen(lastUsed: ScreenSetup?, isPad: Bool) -> ScreenSetup {
        let last = lastUsed ?? .firstUse(isPad: isPad)
        let view = view.view ?? last.view
        return ScreenSetup(
            model: finger.model ?? last.model,
            view: view,
            isKeyboardShown: view == last.view ? last.isKeyboardShown : view == .split && !isPad,
            keyboard: last.keyboard
        )
    }
}

struct MacStart: Equatable, Codable, Sendable {
    var finger: StartFinger?
    var view: StartView?

    var isOwn: Bool {
        finger != nil || view != nil
    }
}

struct StartChoices: Equatable, Codable, Sendable {
    var open = StartOpen.lastUsed
    var setup = StartSetup()
    var macs: [String: MacStart] = [:]

    func setup(of publicKeyHex: String?) -> StartSetup {
        let own = publicKeyHex.flatMap { macs[$0] }
        return StartSetup(finger: own?.finger ?? setup.finger, view: own?.view ?? setup.view)
    }

    var firstSetup: StartSetup {
        if case let .mac(publicKeyHex) = open { setup(of: publicKeyHex) } else { setup }
    }

    func firstMac(leftOpen: String?) -> String? {
        switch open {
        case .lastUsed: leftOpen
        case .list: nil
        case let .mac(publicKeyHex): publicKeyHex
        }
    }

    mutating func forget(_ publicKeyHex: String) {
        macs[publicKeyHex] = nil
        if open == .mac(publicKeyHex: publicKeyHex) {
            open = .lastUsed
        }
    }
}

enum StartPreference {
    private static let choicesKey = "uk.co.comonad.vetro.client.start.choices"
    private static let leftOpenKey = "uk.co.comonad.vetro.client.start.leftOpenMac"

    static func load(from defaults: UserDefaults?) -> StartChoices {
        defaults?.data(forKey: choicesKey).flatMap { try? JSONDecoder().decode(StartChoices.self, from: $0) }
            ?? StartChoices()
    }

    static func save(_ choices: StartChoices, to defaults: UserDefaults?) {
        defaults?.set(try? JSONEncoder().encode(choices), forKey: choicesKey)
    }

    static func leftOpenMac(in defaults: UserDefaults?) -> String? {
        defaults?.string(forKey: leftOpenKey)
    }

    static func setLeftOpenMac(_ publicKeyHex: String?, in defaults: UserDefaults?) {
        defaults?.set(publicKeyHex, forKey: leftOpenKey)
    }

    static func forgetLeftOpenMac(_ publicKeyHex: String, in defaults: UserDefaults?) {
        if leftOpenMac(in: defaults) == publicKeyHex {
            setLeftOpenMac(nil, in: defaults)
        }
    }
}
