import AppKit

enum DesktopWayOut: Equatable {
    enum MacPage {
        case microphone, sound

        var title: String {
            switch self {
            case .microphone: "Open Settings"
            case .sound: "Open Sound Settings"
            }
        }

        var url: URL? {
            switch self {
            case .microphone:
                URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone")
            case .sound: URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input")
            }
        }
    }

    case talk(String)
    case settings(HostFunction)
    case access(HostPermission)
    case page(DesktopBar.Page, title: String)
    case macOS(MacPage)
    case microphone(DictationMicrophone)
    case speechFile(String)
    case whisperFile(String)
    case cancelDownload(DesktopSpeech.Engine)
    case talkWithWhisper
    case speakEnglish

    static let skippedApps = page(.skippedApps, title: "Change…")
    static let microphoneAccess = macOS(.microphone)
    static let sound = macOS(.sound)

    static func voiceSettings(_ title: String) -> Self { page(.microphone, title: title) }

    var opensMicrophone: Bool {
        switch self {
        case .talk, .talkWithWhisper, .microphone: true
        case .settings, .access, .page, .macOS, .speechFile, .whisperFile, .cancelDownload, .speakEnglish: false
        }
    }

    var title: String {
        switch self {
        case let .talk(title), let .page(_, title), let .speechFile(title), let .whisperFile(title): title
        case .settings: "Change…"
        case .access: "Open Settings"
        case let .macOS(page): page.title
        case let .microphone(shown): "Use \(shown.name)"
        case .cancelDownload: "Cancel"
        case .talkWithWhisper: "Talk"
        case .speakEnglish: "Switch to English"
        }
    }
}

extension DesktopAsk {
    func take(_ way: DesktopWayOut, on mac: HostSessionController) async {
        let options = mac.ask.services.preferences
        if way.opensMicrophone, isListening { return }
        switch way {
        case .talk: await pressMicrophone(on: mac)
        case let .settings(function):
            HostSettingsDoor.main.route = HostSettingsRoute(function)
            HostSettingsDoor.main.open()
        case let .access(permission): mac.openSystemSettings(for: permission)
        case let .page(page, _): mac.ask.services.panel.bar.page = page
        case let .macOS(page): _ = page.url.map(NSWorkspace.shared.open)
        case .speechFile:
            await options.speech.language.checkOnce(options.locale)
            options.speech.language.download()
        case .whisperFile: options.speech.download()
        case let .cancelDownload(engine): options.speech.cancelDownload(for: engine)
        case .talkWithWhisper:
            options.speech.select(.whisper)
            await pressMicrophone(on: mac)
        case .speakEnglish: await speakEnglish(on: mac)
        case let .microphone(shown): await listen(through: shown, on: mac)
        }
    }

    private func listen(through shown: DictationMicrophone, on mac: HostSessionController) async {
        guard mac.ask.services.preferences.use(shown) else { return fail(.audioEngineFailed(""), on: mac) }
        await pressMicrophone(on: mac)
    }
}
