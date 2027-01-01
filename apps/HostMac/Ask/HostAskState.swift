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
    let preferences: DesktopPreferences
    let companion: CompanionApp
    let applications: DesktopApplications
    let labels: DesktopButtonLabels
    let shortcut: DesktopShortcut
    let skills: DesktopSkills
    let voiceprint: DesktopVoiceprint
    let calibration = DesktopPhraseCalibration()
    let link = DesktopLink()
    let desktop = DesktopAsk()
    let panel = DesktopAskWindow()
    #if VETRO_WORD_LINE
        let phones = PhoneEars()
    #endif
    private let testModel: (any AskModel)?

    init(
        settings: HostAskSettings,
        model: (any AskModel)? = nil,
        defaults: UserDefaults? = nil,
        vision: DesktopVision? = nil,
        companion: CompanionApp = .unavailable,
        applications: DesktopApplications = .unavailable,
        labels: DesktopButtonLabels = .unavailable,
        skillFolder: URL? = nil,
        voiceprintStore: (any VoiceprintStore)? = nil
    ) {
        self.labels = labels
        self.companion = companion
        self.applications = applications
        self.settings = settings
        testModel = model
        preferences = DesktopPreferences(defaults)
        assistant = AskAssistant(defaults: defaults, vision: vision)
        shortcut = DesktopShortcut(defaults: defaults)
        skills = DesktopSkills(defaults, folder: skillFolder)
        voiceprint = DesktopVoiceprint(defaults: defaults, store: voiceprintStore)
    }

    var model: (any AskModel)? { testModel ?? assistant.model }

    var isListening: Bool { desktop.isListening || calibration.isListening || voiceprint.isCapturingLine }
    var hasOpenMicrophone: Bool {
        desktop.microphone == .open || calibration.hasOpenMicrophone
            || voiceprint.isCapturingLine && preferences.microphones.access() == .allowed
    }

    func stopListening() {
        desktop.stopEverything()
        calibration.cancel()
        voiceprint.cancelEnrollment()
    }

    func closeDesktop() {
        link.disconnect()
        desktop.endTalk()
        desktop.reset()
        desktop.talk.forgetAll()
        desktop.talk.notice = nil
        panel.close()
    }

    static func live(defaults: UserDefaults) -> Self {
        let services = Self(
            settings: HostAskSettings(defaults: defaults),
            defaults: defaults,
            companion: .live,
            applications: .live,
            labels: .live,
            skillFolder: DesktopSkills.home
        )
        services.desktop.talk.catalog = InstalledMacApp.names
        services.assistant.setActive(services.settings.isOn)
        return services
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
    var isGuidance = false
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
