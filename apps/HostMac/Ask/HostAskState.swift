import AccessibilityReader
import AskEngine
import CoreProtocol
import Foundation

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
    let assistant: AskAssistant
    let companion: CompanionApp
    let desktop = DesktopAsk()
    let panel = DesktopAskWindow()
    private let testModel: (any AskModel)?

    init(
        settings: HostAskSettings,
        model: (any AskModel)? = nil,
        defaults: UserDefaults? = nil,
        companion: CompanionApp = .unavailable
    ) {
        self.companion = companion
        self.settings = settings
        testModel = model
        assistant = AskAssistant(defaults: defaults)
    }

    var model: (any AskModel)? { testModel ?? assistant.model }

    func closeDesktop() {
        desktop.reset()
        panel.close()
    }

    static func live(defaults: UserDefaults) -> Self {
        Self(settings: HostAskSettings(defaults: defaults), defaults: defaults, companion: .live)
    }

    static func inMemory() -> Self {
        Self(settings: HostAskSettings(), model: nil)
    }
}

@MainActor
final class HostAskTask {
    var state: AskTask
    let stop = StopMark()
    var look: ScreenLook?
    var work: Task<Void, Never>?
    var watch: Task<Void, Never>?
    var isActing = false
    private(set) var wantedEnd: AskEnd?

    init(state: AskTask) {
        self.state = state
    }

    func stopPress(for end: AskEnd) {
        stop.set()
        wantedEnd = wantedEnd ?? end
    }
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
