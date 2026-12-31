import Foundation

extension DesktopAsk {
    func turnOnAndTalk(on mac: HostSessionController) async {
        mac.turnAsk(true)
        await talkNow(on: mac)
    }

    func talkNow(on mac: HostSessionController) async {
        guard !talk.isOn, await prepareSpeech(on: mac), !talk.isOn else { return }
        await pressMicrophone(on: mac)
    }

    func turnOn(on mac: HostSessionController) async {
        mac.turnAsk(true)
        await prepareSpeech(on: mac)
        if case .fault = talk.notice { talk.notice = nil }
    }

    func speakEnglish(on mac: HostSessionController) async {
        let wasOn = talk.isOn
        endTalk()
        mac.ask.services.preferences.language = "en-US"
        guard await prepareSpeech(on: mac), wasOn else { return }
        await pressMicrophone(on: mac)
    }

    @discardableResult
    private func prepareSpeech(on mac: HostSessionController) async -> Bool {
        let options = mac.ask.services.preferences
        guard options.speech.selected == .apple else { return true }
        let setup = options.speech.language
        await setup.check(options.locale)
        guard mac.ask.isOn else { return false }
        switch setup.status {
        case .ready: return true
        case let .missing(name), let .failed(name):
            setup.download()
            talk.notice = .fault(.speechFile(name))
        case let .downloading(name, _): talk.notice = .fault(.speechFile(name))
        case .unavailable: fail(.unsupportedLocale, on: mac)
        case .checking: break
        }
        return false
    }

    func fail(_ error: DictationBackendError?, on mac: HostSessionController) {
        let options = mac.ask.services.preferences
        guard let error, let fault = DesktopVoiceFault(
            error, locale: options.locale, microphones: options.microphoneChoices
        ) else { return }
        talk.notice = .fault(fault)
        if case .speechFile = fault { Task { await options.speech.language.check(options.locale) } }
    }
}
