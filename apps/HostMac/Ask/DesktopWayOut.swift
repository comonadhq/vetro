import AppKit

enum DesktopWayOut: Equatable {
    case talk(String)
    case settings(HostFunction)
    case access(HostPermission)
    case appAccess
    case voiceSettings(String)
    case microphoneAccess
    case sound
    case speechFile(String)
    case cancelSpeechFile
    case whisperFile(String)
    case cancelWhisper
    case talkWithWhisper

    var title: String {
        switch self {
        case let .talk(title), let .voiceSettings(title), let .speechFile(title), let .whisperFile(title): title
        case .settings, .appAccess: "Change…"
        case .access, .microphoneAccess: "Open Settings"
        case .sound: "Open Sound Settings"
        case .cancelSpeechFile, .cancelWhisper: "Cancel"
        case .talkWithWhisper: "Talk"
        }
    }

    static let microphonePage = URL(
        string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone"
    )
    static let soundPage = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input")
}

extension DesktopAsk {
    func take(_ way: DesktopWayOut, on mac: HostSessionController) async {
        let options = mac.ask.services.preferences
        switch way {
        case .talk: await pressMicrophone(on: mac)
        case let .settings(function):
            HostSettingsDoor.main.route = HostSettingsRoute(function)
            HostSettingsDoor.main.open()
        case let .access(permission): mac.openSystemSettings(for: permission)
        case .appAccess: mac.ask.services.panel.bar.page = .appAccess
        case .voiceSettings: mac.ask.services.panel.bar.page = .voice
        case .microphoneAccess: Self.open(DesktopWayOut.microphonePage)
        case .sound: Self.open(DesktopWayOut.soundPage)
        case .speechFile:
            let setup = options.speech.language
            if setup.status == .checking { await setup.check(options.locale) }
            setup.download()
        case .cancelSpeechFile, .cancelWhisper: options.speech.stopDownloads()
        case .whisperFile: options.speech.download()
        case .talkWithWhisper:
            options.speech.select(.whisper)
            await pressMicrophone(on: mac)
        }
    }

    private static func open(_ page: URL?) {
        if let page { NSWorkspace.shared.open(page) }
    }
}
