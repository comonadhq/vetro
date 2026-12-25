import AccessibilityReader
import AskEngine
import AskModelApple
import CoreProtocol
import Foundation
import Synchronization

final class AskStopMark: Sendable {
    private let mark = Mutex(false)

    var isSet: Bool {
        mark.withLock { $0 }
    }

    func set() {
        mark.withLock { $0 = true }
    }
}

@MainActor
final class HostAskSettings {
    private static let key = "uk.co.comonad.vetro.host.askEnabled"

    private let defaults: UserDefaults?
    private(set) var isOn: Bool

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        isOn = defaults?.bool(forKey: Self.key) ?? false
    }

    func turn(_ isOn: Bool) {
        self.isOn = isOn
        defaults?.set(isOn, forKey: Self.key)
    }
}

@MainActor
struct HostAskServices {
    let settings: HostAskSettings
    let model: (any AskModel)?

    static func live(defaults: UserDefaults) -> Self {
        Self(settings: HostAskSettings(defaults: defaults), model: BuiltInAskModel())
    }

    static func inMemory() -> Self {
        Self(settings: HostAskSettings(), model: nil)
    }
}

struct HostAskTask {
    var state: AskTask
    let stop = AskStopMark()
    var look: ScreenLook?
    var work: Task<Void, Never>?
    var watch: Task<Void, Never>?
    var isActing = false
    var wantedEnd: AskEnd?
}

struct HostAskState {
    let services: HostAskServices
    var isOn: Bool
    var task: HostAskTask?

    @MainActor
    init(services: HostAskServices) {
        self.services = services
        isOn = services.settings.isOn
    }
}
